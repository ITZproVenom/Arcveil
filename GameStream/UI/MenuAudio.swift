import AVFoundation
import UIKit

/// No session changes here. The stream and rumble own the audio session.
@MainActor
final class MenuAudio {
    static let shared = MenuAudio()
    private var player: AVAudioPlayer?
    private var pending: Task<Void, Never>?
    private var cache = [String: Data]()
    private var last = -1.0
    private var streaming = false
    private var enabled: Bool { UserDefaults.standard.object(forKey: "appearance.audio") as? Bool ?? true }

    func setStreaming(_ value: Bool) {
        streaming = value
        if value { stop() }
    }

    func stop() {
        pending?.cancel()
        pending = nil
        player?.stop()
        player = nil
    }

    func play(_ cue: MenuCue, _ theme: MenuTheme) {
        guard enabled, !streaming, !UIAccessibility.isVoiceOverRunning else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard cue != .panel || now - last >= 0.16 else { return }
        last = now
        stop()
        let key = "\(theme.rawValue)/\(cue.rawValue)"
        pending = Task { [weak self] in
            guard let self else { return }
            if self.cache[key] == nil {
                let bytes = await Task.detached(priority: .userInitiated) { cue.render(theme) }.value
                self.cache[key] = bytes
            }
            guard !Task.isCancelled, self.enabled, !self.streaming,
                  UIApplication.shared.applicationState == .active,
                  !AVAudioSession.sharedInstance().isOtherAudioPlaying,
                  let data = self.cache[key], let next = try? AVAudioPlayer(data: data) else { return }
            let volume = UserDefaults.standard.object(forKey: "appearance.audioVolume") as? Double ?? 0.6
            next.volume = Float(volume) * (cue == .panel ? 0.48 : 1)
            self.player = next
            next.play()
        }
    }
}
