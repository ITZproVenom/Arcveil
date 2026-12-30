import Foundation
import Photos
import UIKit

/// Save a decoded native frame without the HUD or touch controls.
@MainActor
enum StreamCapture {
    enum Outcome {
        case saved(width: Int, height: Int, method: String)
        case denied
        case failed(String)

        var message: String {
            switch self {
            case .saved(let width, let height, let method):
                return method.isEmpty
                    ? "Saved to Photos at \(width)×\(height)."
                    : "Saved to Photos at \(width)×\(height) — \(method)."
            case .denied:
                return "Arcveil cannot add to Photos. Allow it in iOS Settings."
            case .failed(let reason):
                return "Screenshot failed: \(reason)"
            }
        }
    }

    static func capture() async -> Outcome {
        if let session = StreamCoordinator.shared.nativeSession {
            guard let image = await session.renderer.snapshot(filtered: NativePreferences.shared.config.filters),
                  let data = image.pngData(), let cg = image.cgImage else { return .failed("no decoded frame") }
            return await save(data, width: cg.width, height: cg.height, method: "Native SDR PNG")
        }
        return .failed("no stream is running")
    }

    private static func save(_ data: Data, width: Int, height: Int, method: String) async -> Outcome {
        let status = await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { continuation.resume(returning: $0) }
        }
        guard status == .authorized || status == .limited else { return .denied }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                // The PNG data is saved as rendered. Going
                // through UIImage again would re-encode it for nothing.
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: data, options: nil)
            }
            AppLog.shared.info("capture", "saved a \(width)×\(height) frame")
            return .saved(width: width, height: height,
                          method: method)
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
