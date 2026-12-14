import Foundation
import CoreVideo
import CoreMedia
import CoreImage
import os.log

enum SharedCameraTransportConfig {
    static let appGroupID = "group.com.abhibhooanand.androidmirror"
    static let directoryName = "VirtualCamera"
    static let fileName = "frames.bin"

    static let magic: UInt32 = 0x414D_4346 // "AMCF"
    static let formatVersion: UInt32 = 1

    static let maxSlotPayloadBytes = 16 * 1024 * 1024
    static let slotHeaderSize = 64
    static let globalHeaderSize = 64
    static let slotStride = slotHeaderSize + maxSlotPayloadBytes
    static let totalFileSize = globalHeaderSize + (2 * slotStride)

    static var sharedFileURL: URL {
        let baseContainer = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupID
        ) ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/\(appGroupID)", isDirectory: true)

        let dir = baseContainer.appendingPathComponent(directoryName, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(fileName, isDirectory: false)
    }
}

/// Non-blocking shared-memory frame publisher that feeds `AndroidMirrorCameraExtension`
/// via the shared App Group container (`group.com.abhibhooanand.androidmirror`).
final class SharedFrameWriter: @unchecked Sendable {
    static let shared = SharedFrameWriter()

    private let writeQueue = DispatchQueue(
        label: "com.abhibhoo.AndroidMirror.sharedFrameWriter",
        qos: .userInteractive
    )
    private let busyLock = NSLock()
    private var isWriting = false

    private var fd: Int32 = -1
    private var mappedPtr: UnsafeMutableRawPointer?
    private var mappedSize: Int = 0
    private var nextSequence: UInt64 = 1

    private lazy var ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let logger = Logger(
        subsystem: "com.abhibhoo.AndroidMirror",
        category: "SharedFrameWriter"
    )

    private init() {}

    deinit {
        closeMapping()
    }

    func enqueue(pixelBuffer: CVPixelBuffer, hostTimeNs: UInt64 = DispatchTime.now().uptimeNanoseconds) {
        busyLock.lock()
        if isWriting {
            busyLock.unlock()
            return
        }
        isWriting = true
        busyLock.unlock()

        let box = SendableBufferBox(value: pixelBuffer)
        writeQueue.async { [weak self] in
            defer {
                self?.busyLock.lock()
                self?.isWriting = false
                self?.busyLock.unlock()
            }
            self?.writeFrame(box.value, hostTimeNs: hostTimeNs)
        }
    }

    func markInactive() {
        writeQueue.async { [weak self] in
            guard let self, let base = self.ensureMapped() else { return }
            base.storeBytes(of: UInt32(0), toByteOffset: 20, as: UInt32.self)
            OSMemoryBarrier()
        }
    }

    private func ensureMapped() -> UnsafeMutableRawPointer? {
        if let ptr = mappedPtr {
            return ptr
        }
        let url = SharedCameraTransportConfig.sharedFileURL
        let newFd = open(url.path, O_RDWR | O_CREAT, S_IRUSR | S_IWUSR | S_IRGRP | S_IWGRP)
        guard newFd >= 0 else {
            logger.error("Failed to open shared frame file: \(errno)")
            return nil
        }

        var st = stat()
        if fstat(newFd, &st) != 0 || st.st_size < SharedCameraTransportConfig.totalFileSize {
            if ftruncate(newFd, off_t(SharedCameraTransportConfig.totalFileSize)) != 0 {
                logger.error("ftruncate failed: \(errno)")
                close(newFd)
                return nil
            }
        }

        let size = SharedCameraTransportConfig.totalFileSize
        let ptr = mmap(nil, size, PROT_READ | PROT_WRITE, MAP_SHARED, newFd, 0)
        guard ptr != MAP_FAILED, let validPtr = ptr else {
            logger.error("mmap failed: \(errno)")
            close(newFd)
            return nil
        }

        let currentMagic = validPtr.load(fromByteOffset: 0, as: UInt32.self)
        if currentMagic != SharedCameraTransportConfig.magic {
            memset(validPtr, 0, SharedCameraTransportConfig.globalHeaderSize)
            validPtr.storeBytes(of: SharedCameraTransportConfig.magic, toByteOffset: 0, as: UInt32.self)
            validPtr.storeBytes(of: SharedCameraTransportConfig.formatVersion, toByteOffset: 4, as: UInt32.self)
            OSMemoryBarrier()
        }

        self.fd = newFd
        self.mappedPtr = validPtr
        self.mappedSize = size
        return validPtr
    }

    private func writeFrame(_ pixelBuffer: CVPixelBuffer, hostTimeNs: UInt64) {
        guard let base = ensureMapped() else { return }

        let sourceBuffer: CVPixelBuffer
        if CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA {
            sourceBuffer = pixelBuffer
        } else if let converted = convertToBGRA(pixelBuffer) {
            sourceBuffer = converted
        } else {
            return
        }

        let width = CVPixelBufferGetWidth(sourceBuffer)
        let height = CVPixelBufferGetHeight(sourceBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(sourceBuffer)
        let payloadBytes = bytesPerRow * height

        guard width > 0, height > 0, payloadBytes > 0,
              payloadBytes <= SharedCameraTransportConfig.maxSlotPayloadBytes else {
            return
        }

        let seq = nextSequence
        nextSequence &+= 1
        let slotIndex = Int(seq % 2)
        let slotBase = base.advanced(by: SharedCameraTransportConfig.globalHeaderSize + slotIndex * SharedCameraTransportConfig.slotStride)

        slotBase.storeBytes(of: seq, toByteOffset: 0, as: UInt64.self)
        OSMemoryBarrier()

        slotBase.storeBytes(of: UInt32(width), toByteOffset: 16, as: UInt32.self)
        slotBase.storeBytes(of: UInt32(height), toByteOffset: 20, as: UInt32.self)
        slotBase.storeBytes(of: UInt32(bytesPerRow), toByteOffset: 24, as: UInt32.self)
        slotBase.storeBytes(of: UInt32(kCVPixelFormatType_32BGRA), toByteOffset: 28, as: UInt32.self)
        slotBase.storeBytes(of: hostTimeNs, toByteOffset: 32, as: UInt64.self)
        slotBase.storeBytes(of: UInt32(payloadBytes), toByteOffset: 40, as: UInt32.self)

        CVPixelBufferLockBaseAddress(sourceBuffer, .readOnly)
        if let srcBase = CVPixelBufferGetBaseAddress(sourceBuffer) {
            let dstPayload = slotBase.advanced(by: SharedCameraTransportConfig.slotHeaderSize)
            memcpy(dstPayload, srcBase, payloadBytes)
        }
        CVPixelBufferUnlockBaseAddress(sourceBuffer, .readOnly)

        OSMemoryBarrier()
        slotBase.storeBytes(of: seq, toByteOffset: 8, as: UInt64.self)
        OSMemoryBarrier()

        base.storeBytes(of: UInt32(slotIndex), toByteOffset: 16, as: UInt32.self)
        base.storeBytes(of: UInt32(1), toByteOffset: 20, as: UInt32.self)
        OSMemoryBarrier()
        base.storeBytes(of: seq, toByteOffset: 8, as: UInt64.self)
    }

    private func convertToBGRA(_ pixelBuffer: CVPixelBuffer) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        var outBuffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &outBuffer
        )
        guard status == kCVReturnSuccess, let outBuffer else { return nil }
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        ciContext.render(ciImage, to: outBuffer)
        return outBuffer
    }

    private struct SendableBufferBox: @unchecked Sendable {
        let value: CVPixelBuffer
    }

    private func closeMapping() {
        if let ptr = mappedPtr, mappedSize > 0 {
            munmap(ptr, mappedSize)
        }
        mappedPtr = nil
        mappedSize = 0
        if fd >= 0 {
            close(fd)
            fd = -1
        }
    }
}
