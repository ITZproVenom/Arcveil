import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

/// Local, silent and independent of an Xbox account. Reference patterns enter
/// the same pixel-buffer and EDR path as remote frames, including screenshots.
struct NativeVideoCheckButton: View {
    @State private var visible = false
    var body: some View {
        Button { visible = true } label: {
            Label("Test SDR and HDR", systemImage: "rectangle.on.rectangle")
        }
        .fullScreenCover(isPresented: $visible) { NativeVideoCheck() }
    }
}

private struct NativeVideoCheck: View {
    @Environment(\.dismiss) private var dismiss
    @State private var renderer = NativeVideoRenderer()
    @State private var source = "SDR"
    @State private var signal = "Waiting for picture"
    @State private var message = ""
    @State private var file: URL?
    @State private var importing = false
    @State private var run = 0

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Display test").font(.headline)
                Spacer()
                Button("Done") { dismiss() }
            }.padding(.horizontal)
            NativeVideoSurface(renderer: renderer)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(signal).font(.subheadline.monospacedDigit())
            if !message.isEmpty { Text(message).font(.caption).multilineTextAlignment(.center) }
            HStack {
                ForEach(["SDR","PQ","HLG"], id: \.self) { value in
                    Button(value) { file = nil; source = value; run += 1 }
                        .tint(source == value && file == nil ? .mint : .secondary)
                }
                Button("Movie…") { importing = true }
                if file != nil {
                    Button { run += 1 } label: { Image(systemName: "arrow.counterclockwise") }
                        .accessibilityLabel("Replay")
                }
            }.buttonStyle(.bordered)
        }
        .padding(.vertical, 8)
        .background(.black)
        .preferredColorScheme(.dark)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.movie]) { result in
            if let url = try? result.get() { file = url; run += 1 }
        }
        .task(id: run) {
            guard renderer.available else { signal = "Metal is unavailable."; return }
            renderer.onColor = { signal = $0 }
            if let file {
                message = "Playing local video without sound."
                do {
                    try await Self.play(file, on: renderer)
                    if !Task.isCancelled { message = "End of video" }
                } catch {
                    if !Task.isCancelled { message = "Cannot decode this file. Try a local HEVC or H.264 movie." }
                }
            } else if let image = Self.ramp(source) {
                renderer.presentFixture(image)
                message = "Generated \(source) test signal · 11 steps above a smooth grayscale ramp"
            } else { message = "Couldn’t allocate a test frame." }
        }
        .onDisappear { renderer.onColor = nil }
    }

    // Limited-range neutral YCbCr with exact code values. No SDR conversion
    // or relabelling. The transfer signal determines the reference curve.
    private static func ramp(_ mode: String) -> CVPixelBuffer? {
        let ten = mode != "SDR", width = 1100, height = 550
        let format = ten ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let attrs: [String:Any] = [kCVPixelBufferMetalCompatibilityKey as String: true,
                                   kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
        var result: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, width, height, format, attrs as CFDictionary, &result) == kCVReturnSuccess,
              let result, CVPixelBufferLockBaseAddress(result, []) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(result, []) }
        for plane in 0...1 {
            guard let base = CVPixelBufferGetBaseAddressOfPlane(result, plane) else { return nil }
            for y in 0..<CVPixelBufferGetHeightOfPlane(result, plane) {
                let row = base.advanced(by: y * CVPixelBufferGetBytesPerRowOfPlane(result, plane))
                for x in 0..<width {
                    let t = y < height/2 ? Double(x/100)/10 : Double(x)/Double(width-1)
                    if ten {
                        row.assumingMemoryBound(to: UInt16.self)[x] = UInt16(plane == 0 ? 64 + (876*t).rounded() : 512) << 6
                    } else {
                        row.assumingMemoryBound(to: UInt8.self)[x] = UInt8(plane == 0 ? 16 + (219*t).rounded() : 128)
                    }
                }
            }
        }
        let transfer = mode == "PQ" ? kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ :
            (mode == "HLG" ? kCVImageBufferTransferFunction_ITU_R_2100_HLG : kCVImageBufferTransferFunction_ITU_R_709_2)
        CVBufferSetAttachment(result, kCVImageBufferTransferFunctionKey, transfer, .shouldPropagate)
        CVBufferSetAttachment(result, kCVImageBufferColorPrimariesKey,
            ten ? kCVImageBufferColorPrimaries_ITU_R_2020 : kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(result, kCVImageBufferYCbCrMatrixKey,
            ten ? kCVImageBufferYCbCrMatrix_ITU_R_2020 : kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        return result
    }

    nonisolated private static func play(_ url: URL, on renderer: NativeVideoRenderer) async throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let movie = AVURLAsset(url: url)
        guard let track = try await movie.loadTracks(withMediaType: .video).first,
              let format = try await track.load(.formatDescriptions).first else { throw CocoaError(.fileReadCorruptFile) }
        let transform = try await track.load(.preferredTransform)
        let angle = Int((atan2(transform.b, transform.a) / .pi * 2).rounded()) * 90
        let atoms = CMFormatDescriptionGetExtension(format, extensionKey:
            kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String:Any]
        let hevc = atoms?["hvcC"] as? Data
        let ten = hevc.map { $0.count > 18 && ($0[17] & 7) == 2 && ($0[18] & 7) == 2 } ?? false
        let pixel = ten ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let reader = try AVAssetReader(asset: movie)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: pixel, kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw CocoaError(.fileReadCorruptFile) }
        reader.add(output)
        guard reader.startReading() else { throw CocoaError(.fileReadCorruptFile) }
        defer { reader.cancelReading() }
        var first: Double?
        let clock = ContinuousClock()
        let start = clock.now
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let image = CMSampleBufferGetImageBuffer(sample) else { continue }
            let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard pts.isFinite else { continue }
            if first == nil { first = pts }
            let offset = pts - (first ?? pts)
            guard (0...86400).contains(offset) else { throw CocoaError(.fileReadCorruptFile) }
            try await clock.sleep(until: start.advanced(by: .seconds(offset)))
            NativeVideoSignal.attachColor(format, to: image)
            renderer.presentFixture(image, rotation: angle)
        }
        if reader.status == .failed || first == nil { throw CocoaError(.fileReadCorruptFile) }
    }
}
