import AVFoundation
import UIKit

@MainActor
final class MenuAudio {
    static let shared = MenuAudio()
    private var player: AVAudioPlayer?
    private var pending: Task<Void, Never>?
    private var cache = [String: Data]()
    private var previous: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?
    private var last = -1.0
    private var streaming = false
    private var enabled: Bool { UserDefaults.standard.object(forKey: "appearance.audio") as? Bool ?? true }

    func setStreaming(_ value: Bool) {
        streaming = value
        if value { suspend() }
    }

    func stop() {
        pending?.cancel()
        pending = nil
        player?.stop()
        player = nil
    }

    /// Only restore a session that is still in our menu configuration.
    /// Never deactivate WebKit's audio session or replace a controller's moviePlayback mode.
    func suspend() {
        stop()
        let session = AVAudioSession.sharedInstance()
        defer { previous = nil }
        guard let previous, session.category == .playback, session.mode == .default,
              session.categoryOptions == [.mixWithOthers] else { return }
        do {
            try session.setCategory(previous.0, mode: previous.1, options: previous.2)
        } catch {
            AppLog.shared.warn("menu", "Could not restore audio mode: \(error.localizedDescription)")
        }
    }

    private func prepare(_ session: AVAudioSession) throws {
        if session.category == .soloAmbient || session.category == .ambient {
            let original = (session.category, session.mode, session.categoryOptions)
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            previous = original
        }
        try session.setActive(true)
    }

    func play(_ cue: MenuCue, _ theme: MenuTheme, test: ((String) -> Void)? = nil) {
        guard enabled, !streaming, test != nil || !UIAccessibility.isVoiceOverRunning else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // Coalesce incidental page appearances only. Every real tab change gets a note.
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
                  let data = self.cache[key] else { return }
            let level = UserDefaults.standard.object(forKey: "appearance.audioVolume") as? Double ?? 0.6
            guard level > 0 else { test?("Raise Menu volume to hear this sound."); return }
            let session = AVAudioSession.sharedInstance()
            do {
                try self.prepare(session)
                let next = try AVAudioPlayer(data: data, fileTypeHint: AVFileType.wav.rawValue)
                next.volume = Float(min(1, level))
                guard next.prepareToPlay(), next.play() else {
                    AppLog.shared.warn("menu", "Menu sound playback did not start")
                    test?("Playback did not start. Check the audio output and try again.")
                    return
                }
                self.player = next
                let route = session.currentRoute.outputs.first?.portName ?? "Current output"
                test?(session.outputVolume == 0 ? "Raise the media volume on your iPhone." :
                    "\(route) · Media volume \(Int(session.outputVolume * 100))%")
            } catch {
                AppLog.shared.warn("menu", "Menu sound failed: \(error.localizedDescription)")
                test?(error.localizedDescription)
            }
        }
    }
}
