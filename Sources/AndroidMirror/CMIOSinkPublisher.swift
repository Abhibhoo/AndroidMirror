import Foundation
import CoreMediaIO
import CoreMedia
import CoreVideo
import os.log

/// Publishes decoded `CVPixelBuffer` frames from `Android Mirror.app` directly into
/// `AndroidMirrorCameraExtension`'s CoreMediaIO `.sink` stream via Mach/IOSurface IPC.
final class CMIOSinkPublisher: @unchecked Sendable {
    static let shared = CMIOSinkPublisher()

    private var targetDeviceUID = "B6F7E290-3C4A-4B5E-9A1D-7F8C2A109E01"
    private var targetDisplayName = "Android Mirror (Rear)"
    private let queue = DispatchQueue(label: "com.abhibhoo.AndroidMirror.cmioSink", qos: .userInteractive)
    private let logger = Logger(subsystem: "com.abhibhoo.AndroidMirror", category: "CMIOSinkPublisher")

    private var deviceID: CMIODeviceID = CMIODeviceID(kCMIODeviceUnknown)
    private var sinkStreamID: CMIOStreamID = CMIOStreamID(kCMIOStreamUnknown)
    private var bufferQueue: CMSimpleQueue?
    private var isStarted = false
    private var cachedFormatDesc: CMVideoFormatDescription?
    private var cachedWidth: Int = 0
    private var cachedHeight: Int = 0
    private var lastConnectAttempt: TimeInterval = 0

    private init() {}

    func setTargetFacing(_ facing: CameraFacing) {
        let nextUID = (facing == .front)
            ? "B6F7E290-3C4A-4B5E-9A1D-7F8C2A109E11"
            : "B6F7E290-3C4A-4B5E-9A1D-7F8C2A109E01"
        let nextName = (facing == .front) ? "Android Mirror (Front)" : "Android Mirror (Rear)"
        queue.async { [weak self] in
            guard let self else { return }
            if self.targetDeviceUID != nextUID {
                self.teardownLocked()
                self.targetDeviceUID = nextUID
                self.targetDisplayName = nextName
                self.lastConnectAttempt = 0
            }
        }
    }

    func enqueue(pixelBuffer: CVPixelBuffer) {
        let box = SendableBufferBox(value: pixelBuffer)
        queue.async { [weak self] in
            self?.sendFrame(box.value)
        }
    }

    func stop() {
        queue.async { [weak self] in
            self?.teardownLocked()
        }
    }

    private func sendFrame(_ pixelBuffer: CVPixelBuffer) {
        if !isStarted {
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastConnectAttempt < 1.0 { return }
            lastConnectAttempt = now
            guard connectSinkStream() else { return }
        }

        guard let bq = bufferQueue else { return }
        if CMSimpleQueueGetCount(bq) >= CMSimpleQueueGetCapacity(bq) {
            // Drop oldest if sink queue is temporarily full
            return
        }

        let w = CVPixelBufferGetWidth(pixelBuffer)
        let h = CVPixelBufferGetHeight(pixelBuffer)
        if cachedFormatDesc == nil || cachedWidth != w || cachedHeight != h {
            var desc: CMVideoFormatDescription?
            if CMVideoFormatDescriptionCreateForImageBuffer(
                allocator: kCFAllocatorDefault,
                imageBuffer: pixelBuffer,
                formatDescriptionOut: &desc
            ) == noErr, let desc {
                cachedFormatDesc = desc
                cachedWidth = w
                cachedHeight = h
            }
        }
        guard let fmtDesc = cachedFormatDesc else { return }

        let now = CMClockGetTime(CMClockGetHostTimeClock())
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 60),
            presentationTimeStamp: now,
            decodeTimeStamp: .invalid
        )

        var sbuf: CMSampleBuffer?
        let status = CMSampleBufferCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: fmtDesc,
            sampleTiming: &timing,
            sampleBufferOut: &sbuf
        )
        guard status == noErr, let sbuf else { return }

        CMSimpleQueueEnqueue(bq, element: Unmanaged.passRetained(sbuf).toOpaque())
    }

    private func connectSinkStream() -> Bool {
        guard let dev = findVirtualCameraDevice() else { return false }
        let streams = getStreams(for: dev)
        for stream in streams {
            if getStreamDirection(stream) == 0 { // 0 = output/sink stream
                var q: Unmanaged<CMSimpleQueue>?
                let noOpAlteredProc: CMIODeviceStreamQueueAlteredProc = { _, _, _ in }
                let qStatus = CMIOStreamCopyBufferQueue(stream, noOpAlteredProc, nil, &q)
                guard qStatus == noErr, let unmanagedQ = q else {
                    logger.error("CMIOStreamCopyBufferQueue failed: \(qStatus)")
                    continue
                }
                let bq = unmanagedQ.takeRetainedValue()
                let startStatus = CMIODeviceStartStream(dev, stream)
                if startStatus == noErr {
                    self.deviceID = dev
                    self.sinkStreamID = stream
                    self.bufferQueue = bq
                    self.isStarted = true
                    logger.info("Connected to Android Mirror Camera sink stream \(stream)")
                    return true
                }
            }
        }
        return false
    }

    private func teardownLocked() {
        if isStarted && deviceID != CMIODeviceID(kCMIODeviceUnknown) && sinkStreamID != CMIOStreamID(kCMIOStreamUnknown) {
            CMIODeviceStopStream(deviceID, sinkStreamID)
        }
        isStarted = false
        deviceID = CMIODeviceID(kCMIODeviceUnknown)
        sinkStreamID = CMIOStreamID(kCMIOStreamUnknown)
        bufferQueue = nil
        cachedFormatDesc = nil
    }

    private func findVirtualCameraDevice() -> CMIODeviceID? {
        var addr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        var dataSize: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, &dataSize) == noErr,
              dataSize > 0 else { return nil }

        let count = Int(dataSize) / MemoryLayout<CMIODeviceID>.size
        var devices = [CMIODeviceID](repeating: CMIODeviceID(kCMIODeviceUnknown), count: count)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, dataSize, &used, &devices) == noErr else {
            return nil
        }

        for dev in devices {
            if let uid = getStringProperty(objectID: dev, selector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceUID)),
               uid == targetDeviceUID {
                return dev
            }
            if let name = getStringProperty(objectID: dev, selector: CMIOObjectPropertySelector(kCMIOObjectPropertyName)),
               name == targetDisplayName || name.contains("Android Mirror Camera") {
                return dev
            }
        }
        return nil
    }

    private func getStreams(for device: CMIODeviceID) -> [CMIOStreamID] {
        var addr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyStreams),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        var dataSize: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(device, &addr, 0, nil, &dataSize) == noErr, dataSize > 0 else {
            return []
        }
        let count = Int(dataSize) / MemoryLayout<CMIOStreamID>.size
        var streams = [CMIOStreamID](repeating: CMIOStreamID(kCMIOStreamUnknown), count: count)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(device, &addr, 0, nil, dataSize, &used, &streams) == noErr else {
            return []
        }
        return streams
    }

    private func getStreamDirection(_ stream: CMIOStreamID) -> UInt32 {
        var addr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOStreamPropertyDirection),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        var direction: UInt32 = 1
        var used: UInt32 = 0
        CMIOObjectGetPropertyData(stream, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &used, &direction)
        return direction
    }

    private func getStringProperty(objectID: CMIOObjectID, selector: CMIOObjectPropertySelector) -> String? {
        var addr = CMIOObjectPropertyAddress(
            mSelector: selector,
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        var cfStr: CFString?
        var used: UInt32 = 0
        let status = withUnsafeMutablePointer(to: &cfStr) { ptr in
            CMIOObjectGetPropertyData(objectID, &addr, 0, nil, UInt32(MemoryLayout<CFString?>.size), &used, ptr)
        }
        guard status == noErr, let cfStr else { return nil }
        return cfStr as String
    }

    private struct SendableBufferBox: @unchecked Sendable {
        let value: CVPixelBuffer
    }
}
