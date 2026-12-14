import Foundation
import AVFoundation
import CoreMedia
import CoreVideo
import VideoToolbox

final class H264StreamDecoder: @unchecked Sendable {
    private let displayLayer: AVSampleBufferDisplayLayer
    private var formatDescription: CMVideoFormatDescription?
    private var decompressionSession: VTDecompressionSession?
    private var spsData: Data?
    private var ppsData: Data?
    private let lock = NSLock()

    var enableVirtualCameraOutput = false
    var onDimensionsChanged: (@Sendable (Int, Int) -> Void)?

    init(displayLayer: AVSampleBufferDisplayLayer) {
        self.displayLayer = displayLayer
    }

    deinit {
        if let session = decompressionSession {
            VTDecompressionSessionInvalidate(session)
        }
    }

    func reset() {
        lock.lock()
        formatDescription = nil
        if let session = decompressionSession {
            VTDecompressionSessionInvalidate(session)
            decompressionSession = nil
        }
        spsData = nil
        ppsData = nil
        lock.unlock()
        DispatchQueue.main.async { [displayLayer] in
            displayLayer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
        }
    }

    func decodePacket(annexBData: Data) {
        let nalUnits = splitAnnexBNALUnits(annexBData)
        guard !nalUnits.isEmpty else { return }

        var sliceNALs: [Data] = []

        for nal in nalUnits {
            guard let firstByte = nal.first else { continue }
            let nalType = firstByte & 0x1F
            switch nalType {
            case 7: // SPS
                lock.lock()
                if spsData != nal {
                    spsData = nal
                    rebuildFormatDescriptionLocked()
                }
                lock.unlock()
            case 8: // PPS
                lock.lock()
                if ppsData != nal {
                    ppsData = nal
                    rebuildFormatDescriptionLocked()
                }
                lock.unlock()
            case 1, 5: // Non-IDR or IDR slice
                sliceNALs.append(nal)
            default:
                break
            }
        }

        guard !sliceNALs.isEmpty else { return }

        lock.lock()
        let fmtDesc = formatDescription
        lock.unlock()
        guard let fmtDesc else { return }

        var avccData = Data()
        for nal in sliceNALs {
            var lengthBE = UInt32(nal.count).bigEndian
            withUnsafeBytes(of: &lengthBE) { avccData.append(contentsOf: $0) }
            avccData.append(nal)
        }

        enqueueAVCC(avccData, formatDescription: fmtDesc)
    }

    private func rebuildFormatDescriptionLocked() {
        guard let sps = spsData, let pps = ppsData else { return }
        var createdDesc: CMVideoFormatDescription?
        let status: OSStatus = sps.withUnsafeBytes { spsRaw in
            pps.withUnsafeBytes { ppsRaw in
                guard let spsBase = spsRaw.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let ppsBase = ppsRaw.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                    return kCMFormatDescriptionError_InvalidParameter
                }
                let pointers: [UnsafePointer<UInt8>] = [spsBase, ppsBase]
                let sizes: [Int] = [sps.count, pps.count]
                return pointers.withUnsafeBufferPointer { ptrBuf in
                    sizes.withUnsafeBufferPointer { sizeBuf in
                        CMVideoFormatDescriptionCreateFromH264ParameterSets(
                            allocator: kCFAllocatorDefault,
                            parameterSetCount: 2,
                            parameterSetPointers: ptrBuf.baseAddress!,
                            parameterSetSizes: sizeBuf.baseAddress!,
                            nalUnitHeaderLength: 4,
                            formatDescriptionOut: &createdDesc
                        )
                    }
                }
            }
        }
        if status == noErr, let createdDesc {
            self.formatDescription = createdDesc
            if enableVirtualCameraOutput {
                rebuildDecompressionSessionLocked(formatDescription: createdDesc)
            }
            let dims = CMVideoFormatDescriptionGetDimensions(createdDesc)
            let w = Int(dims.width)
            let h = Int(dims.height)
            if w > 0 && h > 0 {
                onDimensionsChanged?(w, h)
            }
        }
    }

    private func rebuildDecompressionSessionLocked(formatDescription: CMVideoFormatDescription) {
        if let old = decompressionSession {
            VTDecompressionSessionInvalidate(old)
            decompressionSession = nil
        }
        let destAttrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as NSDictionary
        ]
        var session: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: formatDescription,
            decoderSpecification: nil,
            imageBufferAttributes: destAttrs as CFDictionary,
            outputCallback: nil,
            decompressionSessionOut: &session
        )
        if status == noErr, let session {
            self.decompressionSession = session
        }
    }

    private func enqueueAVCC(_ avccData: Data, formatDescription: CMVideoFormatDescription) {
        let count = avccData.count
        var blockBuffer: CMBlockBuffer?
        let createStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: count,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: count,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard createStatus == kCMBlockBufferNoErr, let blockBuffer else { return }

        let replaceStatus = avccData.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> OSStatus in
            guard let base = raw.baseAddress else { return kCMBlockBufferBadLengthParameterErr }
            return CMBlockBufferReplaceDataBytes(
                with: base,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: count
            )
        }
        guard replaceStatus == kCMBlockBufferNoErr else { return }

        var sampleBuffer: CMSampleBuffer?
        var sampleSize = count
        let sampleStatus = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDescription,
            sampleCount: 1,
            sampleTimingEntryCount: 0,
            sampleTimingArray: nil,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        guard sampleStatus == noErr, let sampleBuffer else { return }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true) {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }

        if enableVirtualCameraOutput {
            lock.lock()
            let vtSession = decompressionSession
            lock.unlock()
            if let vtSession {
                var flagsOut = VTDecodeInfoFlags()
                VTDecompressionSessionDecodeFrame(
                    vtSession,
                    sampleBuffer: sampleBuffer,
                    flags: [],
                    infoFlagsOut: &flagsOut
                ) { status, _, imageBuffer, _, _ in
                    if status == noErr, let pixelBuffer = imageBuffer {
                        CMIOSinkPublisher.shared.enqueue(pixelBuffer: pixelBuffer)
                    }
                }
            }
        }

        DispatchQueue.main.async { [displayLayer] in
            if displayLayer.sampleBufferRenderer.status == .failed {
                displayLayer.sampleBufferRenderer.flush()
            }
            displayLayer.sampleBufferRenderer.enqueue(sampleBuffer)
        }
    }

    private func splitAnnexBNALUnits(_ data: Data) -> [Data] {
        let bytes = [UInt8](data)
        let count = bytes.count
        var units: [Data] = []
        var i = 0
        var nalStart: Int?

        while i < count {
            if i + 3 < count && bytes[i] == 0 && bytes[i + 1] == 0 && bytes[i + 2] == 0 && bytes[i + 3] == 1 {
                if let start = nalStart, i > start {
                    units.append(Data(bytes[start..<i]))
                }
                nalStart = i + 4
                i += 4
            } else if i + 2 < count && bytes[i] == 0 && bytes[i + 1] == 0 && bytes[i + 2] == 1 {
                if let start = nalStart, i > start {
                    units.append(Data(bytes[start..<i]))
                }
                nalStart = i + 3
                i += 3
            } else {
                i += 1
            }
        }
        if let start = nalStart, count > start {
            units.append(Data(bytes[start..<count]))
        } else if nalStart == nil && !data.isEmpty {
            units.append(data)
        }
        return units
    }
}
