import AVFoundation
import UIKit

@MainActor
final class MenuAudio {
    static let shared = MenuAudio()
    private var player: AVAudioPlayer?
    private var pending: Task<Void, Never>?
    private var cache = [MenuCue: Data]()
    private var cachedTheme: MenuTheme?
    private var outgoing: AVAudioPlayer?
    private var fadeTask: Task<Void, Never>?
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
        fadeCurrent()
    }

    /// Let the outgoing attack settle. Keep at most two voices, even if
    /// the user flies across the dock faster than a sample can finish.
    private func fadeCurrent() {
        guard let current = player else { return }
        player = nil
        guard current.isPlaying else { return }
        fadeTask?.cancel()
        outgoing?.stop()
        outgoing = current
        current.setVolume(0, fadeDuration: 0.045)
        fadeTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(55)) }
            catch { return }
            self?.outgoing?.stop()
            self?.outgoing = nil
        }
    }

    /// Only restore a session that is still in our menu configuration.
    /// Never deactivate the stream’s audio session or replace a controller's moviePlayback mode.
    func suspend() {
        pending?.cancel()
        pending = nil
        fadeTask?.cancel()
        fadeTask = nil
        outgoing?.stop()
        outgoing = nil
        player?.stop()
        player = nil
        cache.removeAll()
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
        // A panel can appear in the same frame as a tab or a theme switch.
        if test == nil, cue == .panel || cue == .back, now - last < 0.16 { return }
        last = now
        pending?.cancel()
        if cachedTheme != theme {
            cache.removeAll()
            cachedTheme = theme
        }
        pending = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            if self.cache[cue] == nil {
                let bytes = await Task.detached(priority: .userInitiated) { () -> Data? in
                    guard let url = cue.url(theme) else { return nil }
                    return try? Data(contentsOf: url, options: .mappedIfSafe)
                }.value
                guard !Task.isCancelled else { return }
                guard let bytes else {
                    AppLog.shared.warn("menu", "Missing audio asset: \(cue.assetName(theme))")
                    test?("This sound is unavailable.")
                    return
                }
                self.cache[cue] = bytes
            }
            guard !Task.isCancelled, self.enabled, !self.streaming,
                  UIApplication.shared.applicationState == .active,
                  let data = self.cache[cue] else { return }
            let level = UserDefaults.standard.object(forKey: "appearance.audioVolume") as? Double ?? 0.6
            guard level > 0 else { test?("Raise Menu volume to hear this sound."); return }
            let session = AVAudioSession.sharedInstance()
            do {
                try self.prepare(session)
                let next = try AVAudioPlayer(data: data, fileTypeHint: AVFileType.wav.rawValue)
                next.volume = Float(min(1, level))
                next.prepareToPlay()
                self.fadeCurrent()
                guard next.play() else {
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
