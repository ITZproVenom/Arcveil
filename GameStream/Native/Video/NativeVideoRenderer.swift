import AVFoundation
@preconcurrency import Metal
import SwiftUI
import WebRTC

private extension NativeVideoSignal {
    init(pixel: CVPixelBuffer) {
        let format = CVPixelBufferGetPixelFormatType(pixel)
        let ten = format == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange ||
            format == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
        let value = CVBufferCopyAttachment(pixel, kCVImageBufferTransferFunctionKey, nil) as? String
        let transfer: Transfer
        if value == kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String { transfer = .pq }
        else if value == kCVImageBufferTransferFunction_ITU_R_2100_HLG as String { transfer = .hlg }
        else { transfer = value == nil ? .unknown : .sdr }
        let name = CVBufferCopyAttachment(pixel, kCVImageBufferColorPrimariesKey, nil) as? String
        let primaries: String
        if name == kCVImageBufferColorPrimaries_ITU_R_2020 as String { primaries = "BT.2020" }
        else if name == kCVImageBufferColorPrimaries_P3_D65 as String { primaries = "P3" }
        else if name == kCVImageBufferColorPrimaries_ITU_R_709_2 as String { primaries = "BT.709" }
        else { primaries = name ?? "Unknown" }
        self.init(depth: ten ? 10 : 8, transfer: transfer, primaries: primaries)
    }

    func parameters(_ pixel: CVPixelBuffer, picture: NativePicture, edr: Bool) -> [SIMD4<Float>] {
        let format = CVPixelBufferGetPixelFormatType(pixel)
        let full = format == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange ||
                   format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        let scale: Float = depth == 10 ? 65535 / 256.0 : 255
        let maximum: Float = depth == 10 ? 1023 / 4.0 : 255
        let range = SIMD4<Float>(full ? 0 : 16 / scale, scale / (full ? maximum : 219),
                                 128 / scale, scale / (full ? maximum : 224))
        let matrix = CVBufferCopyAttachment(pixel, kCVImageBufferYCbCrMatrixKey, nil) as? String
        let bt2020 = matrix == kCVImageBufferYCbCrMatrix_ITU_R_2020 as String || (matrix == nil && primaries == "BT.2020")
        let bt601 = matrix == kCVImageBufferYCbCrMatrix_ITU_R_601_4 as String
        let bt709 = CVBufferCopyAttachment(pixel, kCVImageBufferTransferFunctionKey, nil) as? String == kCVImageBufferTransferFunction_ITU_R_709_2 as String
        let color = SIMD4<Float>(bt2020 ? 0.2627 : bt601 ? 0.299 : 0.2126, bt2020 ? 0.0593 : bt601 ? 0.114 : 0.0722,
                                 bt709 ? 4 : Float(transfer.rawValue), primaries == "BT.2020" ? 2 : primaries == "P3" ? 1 : 0)
        let controls = SIMD4<Float>(Float(picture.saturation)/100, Float(picture.brightness)/100,
                                    Float(picture.contrast)/100, Float(picture.sharpness)/10)
        return [range, color, controls, SIMD4<Float>(edr ? 1 : 0, picture.cas ? 1 : 0, picture.quality ? 1 : 0, 0)]
    }

    func metadata(_ pixel: CVPixelBuffer) -> CAEDRMetadata? {
        guard transfer == .pq else { return transfer == .hlg ? .hlg : nil }
        if let master = CVBufferCopyAttachment(pixel, kCVImageBufferMasteringDisplayColorVolumeKey, nil) as? Data,
           master.count == 24 {
            let light = CVBufferCopyAttachment(pixel, kCVImageBufferContentLightLevelInfoKey, nil) as? Data
            return .hdr10(displayInfo: master, contentInfo: light?.count == 4 ? light : nil, opticalOutputScale: 100)
        }
        return .hdr10(minLuminance: 0, maxLuminance: 10000, opticalOutputScale: 100)
    }
}

/// WebRTC callbacks only replace the pending frame. A display tick takes the
/// newest available frame. Keep at most two GPU submissions outstanding.
final class NativeVideoRenderer: NSObject, RTCVideoRenderer, @unchecked Sendable {
    private struct Frame: @unchecked Sendable {
        let image: CVPixelBuffer
        let rotation: Int
        let timestamp: UInt32
        let arrival = CACurrentMediaTime()
    }
    private let lock = NSLock()
    private var pending: Frame?
    private var last: Frame?
    private var skipped = 0
    private var lastArrival: Double?
    private let slots = DispatchSemaphore(value: 2)
    private let device = MTLCreateSystemDefaultDevice()
    private var cache: CVMetalTextureCache?
    private var pipeline: MTLRenderPipelineState?
    private var queue: MTLCommandQueue?
    private let space = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
    private var pacing = NativeFramePacer()
    private var presentation = NativePresentationTracker()
    private var previousTransfer: NativeVideoSignal.Transfer?
    private var previousMastering: Data?
    private var previousLight: Data?

    @MainActor func report(at now: Double) -> (fps: Int, p95: Int?) { presentation.report(at: now) }
    private var picture = NativePicture()
    private var status = ""
    var onColor: ((String) -> Void)?
    var onPresented: ((UInt32, Int, Int) -> Void)?
    var available: Bool { pipeline != nil && queue != nil && cache != nil }
    var replacedFrames: Int { lock.withLock { skipped } }

    override init() {
        super.init()
        guard let device, let library = device.makeDefaultLibrary() else { return }
        queue = device.makeCommandQueue()
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "arcveilVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "arcveilFragment")
        descriptor.colorAttachments[0].pixelFormat = .rgba16Float
        pipeline = try? device.makeRenderPipelineState(descriptor: descriptor)
    }

    func setSize(_ size: CGSize) {}
    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame, let image = (frame.buffer as? RTCCVPixelBuffer)?.pixelBuffer ??
            (frame.buffer as? NativePlanarBuffer)?.image else { return }
        enqueue(Frame(image: image, rotation: Int(frame.rotation.rawValue), timestamp: UInt32(bitPattern: frame.timeStamp)))
    }

    func presentFixture(_ pixel: CVPixelBuffer, rotation: Int = 0) {
        enqueue(Frame(image: pixel, rotation: rotation, timestamp: 0))
    }

    private func enqueue(_ frame: Frame) {
        lock.withLock {
            if let pending, pending.arrival != lastArrival { skipped += 1 }
            pending = frame
        }
    }

    @MainActor func update(_ settings: NativePicture) {
        if picture != settings {
            picture = settings
            redraw()
        }
    }

    @MainActor func redraw() {
        lock.withLock { if pending == nil { pending = last } }
    }

    @MainActor func configure(_ layer: CAMetalLayer) {
        previousTransfer = nil
        layer.device = device
        layer.pixelFormat = .rgba16Float
        layer.colorspace = space
        layer.isOpaque = true
        layer.framebufferOnly = true
        layer.allowsNextDrawableTimeout = true
        layer.maximumDrawableCount = 3
        redraw()
    }

    private func encode(_ frame: Frame, _ signal: NativeVideoSignal, to target: MTLTexture,
                        picture: NativePicture, edr: Bool) -> MTLCommandBuffer? {
        guard let cache, let pipeline, let command = queue?.makeCommandBuffer() else { return nil }
        let pixel = frame.image
        guard CVPixelBufferGetPlaneCount(pixel) == 2 else { return nil }
        func texture(_ plane: Int, _ format: MTLPixelFormat) -> CVMetalTexture? {
            var result: CVMetalTexture?
            let code = CVMetalTextureCacheCreateTextureFromImage(nil, cache, pixel, nil, format,
                CVPixelBufferGetWidthOfPlane(pixel, plane), CVPixelBufferGetHeightOfPlane(pixel, plane), plane, &result)
            return code == kCVReturnSuccess ? result : nil
        }
        guard let y = texture(0, signal.depth == 10 ? .r16Unorm : .r8Unorm),
              let uv = texture(1, signal.depth == 10 ? .rg16Unorm : .rg8Unorm),
              let luma = CVMetalTextureGetTexture(y), let chroma = CVMetalTextureGetTexture(uv) else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        var rotation = UInt32((frame.rotation + 360) % 360 / 90)
        let size = CGSize(width: target.width, height: target.height)
        let source = rotation % 2 == 0 ? CGSize(width: luma.width, height: luma.height) : CGSize(width: luma.height, height: luma.width)
        let rect = picture.viewport(source: source, target: size)
        var region = SIMD4<Float>(Float(rect.minX / size.width), Float(rect.minY / size.height),
                                  Float(rect.width / size.width), Float(rect.height / size.height))
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&region, length: 16, index: 0)
        encoder.setVertexBytes(&rotation, length: 4, index: 1)
        encoder.setFragmentTexture(luma, index: 0)
        encoder.setFragmentTexture(chroma, index: 1)
        signal.parameters(pixel, picture: picture, edr: edr).withUnsafeBytes { bytes in
            encoder.setFragmentBytes(bytes.baseAddress!, length: bytes.count, index: 0)
        }
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        command.addCompletedHandler { _ in withExtendedLifetime((pixel, y, uv)) {} }
        return command
    }

    @MainActor func tick(_ layer: CAMetalLayer, now: Double, capable: Bool) {
        guard available, lock.withLock({ pending != nil }), pacing.admit(at: now, limit: picture.fpsLimit),
              slots.wait(timeout: .now()) == .success else { return }
        guard let frame = lock.withLock({ let next = pending; pending = nil; return next }) else { slots.signal(); return }
        let signal = NativeVideoSignal(pixel: frame.image)
        let edr = signal.useEDR(capable: capable && CAEDRMetadata.isAvailable)
        let mastering = edr ? CVBufferCopyAttachment(frame.image, kCVImageBufferMasteringDisplayColorVolumeKey, nil) as? Data : nil
        let light = edr ? CVBufferCopyAttachment(frame.image, kCVImageBufferContentLightLevelInfoKey, nil) as? Data : nil
        if layer.wantsExtendedDynamicRangeContent != edr || previousTransfer != signal.transfer ||
            previousMastering != mastering || previousLight != light {
            layer.wantsExtendedDynamicRangeContent = edr
            layer.edrMetadata = edr ? signal.metadata(frame.image) : nil
            previousTransfer = signal.transfer
            previousMastering = mastering
            previousLight = light
        }
        guard let drawable = layer.nextDrawable(),
              let command = encode(frame, signal, to: drawable.texture, picture: picture, edr: edr) else {
            slots.signal()
            return
        }
        last = frame
        lock.withLock { lastArrival = frame.arrival }
        let label = signal.label(capable: edr)
        if status != label { status = label; onColor?(label) }
        drawable.addPresentedHandler { [weak self] drawable in
            let display = drawable.presentedTime
            guard display > 0 else { return }
            DispatchQueue.main.async {
                guard let self, self.presentation.presented(arrival: frame.arrival, display: display) else { return }
                self.onPresented?(frame.timestamp, CVPixelBufferGetWidth(frame.image), CVPixelBufferGetHeight(frame.image))
            }
        }
        command.addCompletedHandler { [slots] _ in slots.signal() }
        command.present(drawable)
        command.commit()
    }

    @MainActor func snapshot(filtered: Bool) async -> UIImage? {
        guard let device, let frame = last else { return nil }
        let w = CVPixelBufferGetWidth(frame.image), h = CVPixelBufferGetHeight(frame.image)
        let swap = frame.rotation % 180 != 0
        let spec = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float,
            width: swap ? h : w, height: swap ? w : h, mipmapped: false)
        spec.usage = [.renderTarget, .shaderRead]
        var settings = filtered ? picture : NativePicture()
        settings.aspect = "default"
        guard let texture = device.makeTexture(descriptor: spec),
              let command = encode(frame, NativeVideoSignal(pixel: frame.image), to: texture,
                                   picture: settings, edr: false) else { return nil }
        return await withCheckedContinuation { continuation in
            command.addCompletedHandler { [space] result in
                guard result.status == .completed, let image = CIImage(mtlTexture: texture, options: [.colorSpace: space])?.oriented(.downMirrored),
                      let output = CIContext(mtlDevice: device).createCGImage(image, from: image.extent, format: .RGBA8,
                          colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else { continuation.resume(returning: nil); return }
                continuation.resume(returning: UIImage(cgImage: output))
            }
            command.commit()
        }
    }
}

struct NativeVideoSurface: UIViewRepresentable {
    let renderer: NativeVideoRenderer
    func makeUIView(context: Context) -> MetalSurface { MetalSurface(renderer) }
    func updateUIView(_ view: MetalSurface, context: Context) {}
    static func dismantleUIView(_ view: MetalSurface, coordinator: ()) { view.stop() }

    final class MetalSurface: UIView {
        override class var layerClass: AnyClass { CAMetalLayer.self }
        private var link: CADisplayLink?
        private let renderer: NativeVideoRenderer
        init(_ renderer: NativeVideoRenderer) {
            self.renderer = renderer
            super.init(frame: .zero)
            renderer.configure(layer as! CAMetalLayer)
            isUserInteractionEnabled = false
        }
        required init?(coder: NSCoder) { nil }
        func stop() { link?.invalidate(); link = nil }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            stop()
            guard let window else { return }
            link = window.windowScene?.screen.displayLink(withTarget: self, selector: #selector(refresh(_:)))
            link?.add(to: .main, forMode: .common)
            setNeedsLayout()
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            guard let screen = window?.windowScene?.screen, bounds.width > 0, bounds.height > 0 else { return }
            let surface = layer as! CAMetalLayer
            surface.drawableSize = CGSize(width: bounds.width * screen.scale, height: bounds.height * screen.scale)
            renderer.redraw()
        }
        @objc private func refresh(_ tick: CADisplayLink) {
            guard let screen = window?.windowScene?.screen, !bounds.isEmpty else { return }
            renderer.tick(layer as! CAMetalLayer, now: tick.targetTimestamp, capable: screen.potentialEDRHeadroom > 1)
        }
    }
}
