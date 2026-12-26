import WebRTC
import VideoToolbox

// Adapted from iGreenLight's VideoCodecs.swift (Andre Encarnacao, MIT).
// M159 supplies HEVC depacketization, but no Apple HEVC decoder.
final class NativeDecoderFactory: NSObject, RTCVideoDecoderFactory {
    private let system = RTCDefaultVideoDecoderFactory()

    func supportedCodecs() -> [RTCVideoCodecInfo] {
        var formats = system.supportedCodecs().filter { $0.name.uppercased() == "H264" }
        for profile in ["4d001f", "640033"] {
            formats.append(RTCVideoCodecInfo(name: "H264", parameters: [
                "profile-level-id": profile, "packetization-mode": "1", "level-asymmetry-allowed": "1"
            ]))
        }
        if VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC) {
            for profile in ["1", "2"] {
                formats.append(RTCVideoCodecInfo(name: "H265", parameters: [
                    "profile-id": profile, "tier-flag": "0", "level-id": "153", "tx-mode": "SRST"
                ]))
            }
        }
        return formats
    }

    func createDecoder(_ info: RTCVideoCodecInfo) -> RTCVideoDecoder? {
        if info.name.uppercased() == "H265" { return NativeHEVCDecoder() }
        return system.createDecoder(info)
    }
}

/// libwebrtc retains native ObjC buffers all the way to the renderer. Its stock
/// RTCCVPixelBuffer only declares 8-bit formats. Never send HDR through I420.
final class NativePlanarBuffer: NSObject, RTCVideoFrameBuffer {
    let image: CVPixelBuffer
    var width: Int32 { Int32(CVPixelBufferGetWidth(image)) }
    var height: Int32 { Int32(CVPixelBufferGetHeight(image)) }
    init(_ image: CVPixelBuffer) { self.image = image }

    // Required by RTCVideoFrameBuffer for other, explicitly 8-bit RTC sinks.
    func toI420() -> RTCI420BufferProtocol {
        let dst = RTCMutableI420Buffer(width: width, height: height)
        guard CVPixelBufferLockBaseAddress(image, .readOnly) == kCVReturnSuccess else { return dst }
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        for plane in 0...1 {
            guard let base = CVPixelBufferGetBaseAddressOfPlane(image, plane) else { continue }
            for row in 0..<CVPixelBufferGetHeightOfPlane(image, plane) {
                let src = base.advanced(by: row * CVPixelBufferGetBytesPerRowOfPlane(image, plane))
                    .assumingMemoryBound(to: UInt16.self)
                for x in 0..<CVPixelBufferGetWidthOfPlane(image, plane) {
                    if plane == 0 { dst.mutableDataY[row * Int(dst.strideY) + x] = UInt8(src[x] >> 8) }
                    else {
                        dst.mutableDataU[row * Int(dst.strideU) + x] = UInt8(src[2*x] >> 8)
                        dst.mutableDataV[row * Int(dst.strideV) + x] = UInt8(src[2*x+1] >> 8)
                    }
                }
            }
        }
        return dst
    }
}

extension NativeVideoSignal {
    static func attachColor(_ description: CMFormatDescription, to image: CVPixelBuffer,
                            mastering: Data? = nil, light: Data? = nil) {
        for key in [kCVImageBufferColorPrimariesKey, kCVImageBufferTransferFunctionKey,
                    kCVImageBufferYCbCrMatrixKey, kCVImageBufferMasteringDisplayColorVolumeKey,
                    kCVImageBufferContentLightLevelInfoKey] {
            if CVBufferCopyAttachment(image, key, nil) == nil,
               let value = CMFormatDescriptionGetExtension(description, extensionKey: key) {
                CVBufferSetAttachment(image, key, value, .shouldPropagate)
            }
        }
        if let mastering {
            CVBufferSetAttachment(image, kCVImageBufferMasteringDisplayColorVolumeKey, mastering as CFData, .shouldPropagate)
        }
        if let light {
            CVBufferSetAttachment(image, kCVImageBufferContentLightLevelInfoKey, light as CFData, .shouldPropagate)
        }
    }
}

private final class NativeHEVCDecoder: NSObject, RTCVideoDecoder {
    private var callback: RTCVideoDecoderCallback?
    private var session: VTDecompressionSession?
    private var format: CMVideoFormatDescription?
    private var parameters = [Int: Data]()
    private var mastering: Data?
    private var light: Data?

    func setCallback(_ callback: @escaping RTCVideoDecoderCallback) { self.callback = callback }
    func startDecode(withNumberOfCores numberOfCores: Int32) -> Int { 0 }
    func implementationName() -> String { "Arcveil VideoToolbox HEVC" }
    private func invalidate() {
        if let session {
            VTDecompressionSessionWaitForAsynchronousFrames(session)
            VTDecompressionSessionInvalidate(session)
        }
        session = nil
        format = nil
        mastering = nil
        light = nil
    }
    func release() -> Int {
        invalidate()
        callback = nil
        parameters.removeAll()
        return 0
    }

    func decode(_ encodedImage: RTCEncodedImage, missingFrames: Bool,
                codecSpecificInfo info: RTCCodecSpecificInfo?, renderTimeMs: Int64) -> Int {
        guard let frame = NativeHEVCFrame(encodedImage.buffer) else { return -1 }
        if frame.parameters.contains(where: { parameters[$0.key] != $0.value }) {
            invalidate()
            parameters.merge(frame.parameters) { _, new in new }
        }
        if session == nil, parameters.count == 3, !configure() { return -1 }
        mastering = frame.mastering ?? mastering
        light = frame.light ?? light
        guard frame.hasPicture else { return 0 }
        guard let session, let format, let callback else { return -1 }
        var block: CMBlockBuffer?
        var size = frame.sample.count
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: size,
            blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: size,
            flags: 0, blockBufferOut: &block) == noErr, let block else { return -1 }
        let copied = frame.sample.withUnsafeBytes { bytes in
            CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: size)
        }
        let rtp = encodedImage.timeStamp
        let rotation = encodedImage.rotation
        var time = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(value: Int64(rtp), timescale: 90000),
                                      decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard copied == noErr, CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format,
            sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &time, sampleSizeEntryCount: 1,
            sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sample else { return -1 }
        let status = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) {
            [mastering, light] result, _, image, pts, _ in
            guard result == noErr, let image else { return }
            NativeVideoSignal.attachColor(format, to: image, mastering: mastering, light: light)
            let buffer: RTCVideoFrameBuffer
            switch CVPixelBufferGetPixelFormatType(image) {
            case kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr10BiPlanarFullRange:
                buffer = NativePlanarBuffer(image)
            default: buffer = RTCCVPixelBuffer(pixelBuffer: image)
            }
            let output = RTCVideoFrame(buffer: buffer, rotation: rotation, timeStampNs: Int64(rtp) * 1_000_000 / 90)
            output.timeStamp = Int32(bitPattern: rtp)
            callback(output)
        }
        if status != noErr { invalidate(); return -1 }
        return 0
    }

    private func configure() -> Bool {
        guard let vps = parameters[32], let sps = parameters[33], let pps = parameters[34],
              let depth = NativeHEVCFrame.bitDepth(sps: sps) else { return false }
        var desc: CMFormatDescription?
        let code = vps.withUnsafeBytes { v in sps.withUnsafeBytes { s in pps.withUnsafeBytes { p in
            let sets = [v, s, p].map { $0.bindMemory(to: UInt8.self).baseAddress! }
            return CMVideoFormatDescriptionCreateFromHEVCParameterSets(allocator: nil, parameterSetCount: 3,
                parameterSetPointers: sets, parameterSetSizes: [v.count, s.count, p.count],
                nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &desc)
        } } }
        guard code == noErr, let desc else { return false }
        let full = CMFormatDescriptionGetExtension(desc, extensionKey: kCMFormatDescriptionExtension_FullRangeVideo) as? Bool == true
        let pixel: OSType
        if depth == 10 { pixel = full ? kCVPixelFormatType_420YpCbCr10BiPlanarFullRange : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange }
        else { pixel = full ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange }
        let attrs: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: pixel,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:], kCVPixelBufferMetalCompatibilityKey as String: true]
        let spec = [kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder as String: true]
        guard VTDecompressionSessionCreate(allocator: nil, formatDescription: desc, decoderSpecification: spec as CFDictionary,
                imageBufferAttributes: attrs as CFDictionary, outputCallback: nil, decompressionSessionOut: &session) == noErr,
              let session else { return false }
        VTSessionSetProperty(session, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        format = desc
        return true
    }
}
