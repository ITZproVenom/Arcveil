import Foundation
import Combine
import UIKit

/// The live numbers for one moment of a stream, read from WebRTC.
struct StreamStats: Equatable, Sendable {
    var fps = 0
    var bitrateKbps = 0
    var rttMs = 0
    var jitterMs = 0
    var packetsLost = 0
    var framesDropped = 0
    var presentedFPS = 0
    var renderP95ms: Int?
    var framesReplaced = 0
    var decodeMs = 0
    var width = 0
    var height = 0
    var codec = ""
    var sampleSeconds: Double = 0
    var powerEfficientDecoder: Bool?
    var bytesReceived: UInt64 = 0
    var bytesSent: UInt64 = 0

    var decoderEfficiency: String {
        guard let powerEfficientDecoder else { return "Not reported" }
        return powerEfficientDecoder ? "Power efficient" : "Not power efficient"
    }

    init() {}

    init(payload: [String: Any]) {
        func number(_ key: String) -> Int {
            guard let value = payload[key] as? Int, (0...Int(Int32.max)).contains(value) else { return 0 }
            return value
        }
        if let interval = payload["sampleSeconds"] as? Double, (0...15).contains(interval) {
            sampleSeconds = interval
        }
        powerEfficientDecoder = payload["powerEfficientDecoder"] as? Bool
        fps = number("fps")
        bitrateKbps = number("bitrateKbps")
        rttMs = number("rttMs")
        jitterMs = number("jitterMs")
        packetsLost = number("packetsLost")
        framesDropped = number("framesDropped")
        decodeMs = number("decodeMs")
        width = number("width")
        height = number("height")
        codec = (payload["codec"] as? String ?? "").uppercased()
    }

    var resolution: String { width > 0 && height > 0 ? "\(width)×\(height)" : "" }

    /// Connection quality, judged the way a player would: latency first,
    /// then whether frames are actually arriving.
    enum Quality { case good, fair, poor }

    var quality: Quality {
        if rttMs > 120 || fps < 30 { return .poor }
        if rttMs > 70 || fps < 50 { return .fair }
        return .good
    }
}

/// Owns a play session from the moment Play is pressed until the stream ends.
///
/// The phases exist so the interface can tell the truth about what is
/// happening. 1.x hid its loading overlay as soon as the launch page loaded
/// and had nowhere to show an error, so a failed session looked identical to a
/// black screen that was still connecting.
@MainActor
final class StreamCoordinator: ObservableObject {
    static let shared = StreamCoordinator()

    enum Phase: Equatable {
        case idle
        case connecting(String)
        case playing
        case failed(String)

        var isActive: Bool { self != .idle }
        var isConnecting: Bool {
            if case .connecting = self { return true }
            return false
        }
    }

    /// Whether the player has to sign in before the game can be tried
    /// again.
    ///
    /// "Try again" cannot fix a session that is not there: the button did
    /// nothing at all, and the player had no way to sign in from the screen
    /// that told them to.
    @Published private(set) var needsSignIn = false

    @Published private(set) var game: Game?
    @Published private(set) var phase: Phase = .idle {
        didSet {
            if case .failed = phase {
                UIApplication.shared.isIdleTimerDisabled = AppSettings.shared.keepAwake
            }
        }
    }
    /// The result of the last HUD command, shown briefly over the stream.
    /// Digging a log out of Settings after the fact is not a reasonable way
    /// to find out whether a button you just pressed did anything.
    @Published private(set) var notice: String?
    private var noticeTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var reconnectAttempts = 0
    // Invalidate callbacks from a previous launch, reconnect or exit.
    private var sessionGeneration = 0
    /// Running totals, so a session can report how it actually played.
    private var sampledSeconds = 0.0
    private var fpsTotal = 0.0
    private var rttTotal = 0.0
    private var bitrateTotal = 0.0
    private var poorSince: Date?
    private var reducedQuality = false
    /// The last reading of the connection's lost-packet count, so the change
    /// between two readings can be looked at.
    private var lastPacketsLost: Int?
    /// Bumped when the player asks for the overlay.
    @Published var overlayRequest = 0

    @Published private(set) var resolution: String = ""
    /// Identifies the recording source across launches and retries.
    @Published private(set) var reloadToken = 0
    /// The live WebRTC numbers, or nil before the first sample arrives.
    @Published private(set) var stats: StreamStats?

    private(set) var startedAt: Date?
    private var launchRequestedAt: Date?
    private var playingSince: Date?
    private var accumulatedPlaytime: TimeInterval = 0
    private var clipTransitionPending = false
    private var pendingClipAction: (@MainActor () -> Void)?
    private var bypassClipWait = false
    private var launchDeadline: Date?
    private var maximumLaunchDeadline: Date?

    func elapsedTime(at now: Date) -> TimeInterval {
        if startedAt == nil { return launchRequestedAt.map { max(0, now.timeIntervalSince($0)) } ?? 0 }
        return accumulatedPlaytime + (playingSince.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }

    private func pausePlayClock() {
        if let since = playingSince {
            accumulatedPlaytime += max(0, Date().timeIntervalSince(since))
            playingSince = nil
        }
    }

    /// The recorder owns the live document until the last encoded chunk has
    /// arrived. Serialize user transitions rather than releasing that page
    /// while an asynchronous recording start/stop is still in flight.
    private func deferForClip(_ action: @escaping @MainActor () -> Void) -> Bool {
        if bypassClipWait { return false }
        if clipTransitionPending {
            pendingClipAction = action
            return true
        }
        guard StreamRecorder.shared.needsFinalization else { return false }
        pendingClipAction = action
        clipTransitionPending = true
        show(notice: "Finishing your recording…")
        Task { @MainActor [weak self] in
            let finished = await StreamRecorder.shared.finishBeforeTransition()
            guard let self else { return }
            self.clipTransitionPending = false
            let next = self.pendingClipAction
            self.pendingClipAction = nil
            self.bypassClipWait = !finished
            next?()
            self.bypassClipWait = false
        }
        return true
    }
    private var watchdog: Task<Void, Never>?
    private let log = AppLog.shared

    private init() {}

    @Published private(set) var nativeSession: NativeStreamSession?
    private func startNative(_ game: Game) {
        let session = NativeStreamSession(game: game, regionName: CloudServers.shared.chosen)
        nativeSession = session
        session.start()
    }

    func nativeNeedsLogin(_ session: NativeStreamSession) {
        guard nativeSession === session else { return }
        session.stop()
        XboxAuth.shared.requireRenewal()
        requestSignIn()
    }

    func nativeConsoleBlocked(_ session: NativeStreamSession, _ issue: ConsoleAuthorizationError) {
        guard nativeSession === session, case .connecting = phase else { return }
        session.stop()
        reconnectTask?.cancel()
        reconnectTask = nil
        watchdog?.cancel()
        watchdog = nil
        needsSignIn = issue == .systemSignInRequired
        phase = .failed(issue.localizedDescription)
        log.warn("stream", "ReadyToConnect authorization stopped (\(issue))")
    }

    func nativeFailure(_ session: NativeStreamSession, _ detail: String) {
        guard nativeSession === session else { return }
        if deferForClip({ [weak self] in self?.nativeFailure(session, detail) }) { return }
        session.stop()
        streamFailed(message: detail)
    }

    // MARK: - Session control

    /// The game waiting for a server to be chosen, when the player asked
    /// to be shown the servers before a launch.
    @Published var serverPickerGame: Game?

    func play(_ game: Game) {
        // When the player wants to pick a server, the choice is made before
        // anything starts: the session is created against the server that
        // was picked, and it cannot be moved afterwards.
        // The picker is not offered while a game is running: the player
        // would be left looking at the old game with a sheet over it, and
        // the session cannot be moved to another server once it exists.
        if AppSettings.shared.pickServerBeforePlay, !CloudServers.shared.servers.isEmpty,
           !phase.isActive {
            serverPickerGame = game
            return
        }
        launch(game, on: nil)
    }

    /// Starts a game, on the server the player chose.
    func launch(_ game: Game, on server: CloudServer?) {
        if deferForClip({ [weak self] in self?.launch(game, on: server) }) { return }
        nativeSession?.stop()
        nativeSession = nil
        if self.game != nil {
            recordFinishedSession()
            SessionGuard.shared.end()
            ControllerRumble.shared.stop()
        }
        startedAt = nil
        playingSince = nil
        accumulatedPlaytime = 0
        serverPickerGame = nil
        sessionGeneration &+= 1
        noticeTask?.cancel()
        notice = nil
        watchdog?.cancel()
        watchdog = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        // Automatic selection must clear a previous explicit choice.
        CloudServers.shared.chosen = server?.name ?? ""
        if let server { log.info("servers", "playing on \(server.shortName)") }
        // NativeStreamSession verifies the login before contacting Xbox.
        // Keep its recovery UI available if the grant expires after selection.
        needsSignIn = false
        log.info("stream", "launching \(game.title) (\(game.id))")
        self.game = game
        resolution = ""
        launchRequestedAt = Date()
        reloadToken &+= 1
        phase = .connecting("Starting \(game.title)")
        UIApplication.shared.isIdleTimerDisabled = true
        // A new session deserves a clean attempt at every rumble route, even
        // one that refused to start earlier.
        ControllerRumble.shared.retryAllRoutes(reason: "stream start")
        resetSessionMetrics()
        GamepadBridge.shared.beginSession()
        SessionGuard.shared.begin()
        startWatchdog()
        startNative(game)

        // Measuring afterwards would be pointless; this runs alongside the
        // launch and only speaks up when the answer is bad.
        if AppSettings.shared.preflightCheck {
            let generation = sessionGeneration
            Task { [weak self] in
                let reading = await NetworkCheck.shared.measure()
                guard let self, self.sessionGeneration == generation,
                      self.phase.isActive, reading.isPoor else { return }
                self.show(notice: reading.verdict)
            }
        }
    }

    private func requestSignIn() {
        reconnectTask?.cancel()
        reconnectTask = nil
        watchdog?.cancel()
        watchdog = nil
        needsSignIn = true
        phase = .failed("Reconnect your Microsoft account to continue this game.")
    }

    func resumeAfterSignIn(forConsole confirmed: NativeStreamSession? = nil) {
        guard needsSignIn, case .failed = phase, game != nil,
              XboxAuth.shared.state.isSignedIn, !XboxAuth.shared.renewalRequired else { return }
        if let current = nativeSession, current.consoleIssue != nil {
            guard current === confirmed, current.consoleIssue == .systemSignInRequired else { return }
        }
        needsSignIn = false
        retry()
    }

    /// Rejoin the selected game with a fresh native peer.
    ///
    /// `resettingBudget` is what separates the player pressing "Try again"
    /// from the app rejoining on its own. Without it, the three automatic
    /// attempts were spent for the rest of the session: a manual retry
    /// afterwards worked, but the next drop was reported as an error instead
    /// of being rejoined. The quality latch has the same problem in reverse,
    /// so a fresh attempt starts with fresh measurements.
    func retry(resettingBudget: Bool = true) {
        if deferForClip({ [weak self] in self?.retry(resettingBudget: resettingBudget) }) { return }
        guard let game else { return }
        if let issue = nativeSession?.consoleIssue {
            guard issue == .systemSignInRequired, !needsSignIn else { return }
        }
        pausePlayClock()
        launchRequestedAt = Date()
        nativeSession?.stop()
        log.info("stream", "retrying \(game.title)")
        if resettingBudget { reconnectAttempts = 0 }
        reconnectTask?.cancel()
        reconnectTask = nil
        sessionGeneration &+= 1
        ControllerRumble.shared.stop()
        resetConnectionState()
        GamepadBridge.shared.syncTouchControls()
        phase = .connecting("Reconnecting to \(game.title)")
        UIApplication.shared.isIdleTimerDisabled = true
        reloadToken &+= 1
        startWatchdog()
        startNative(game)
    }

    /// Leaves the stream and writes the session into Activity.
    func exit() {
        if deferForClip({ [weak self] in self?.exit() }) { return }
        pausePlayClock()
        sessionGeneration &+= 1
        noticeTask?.cancel()
        watchdog?.cancel()
        watchdog = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        SessionGuard.shared.end()
        ControllerRumble.shared.stop()
        nativeSession?.stop()
        nativeSession = nil
        GamepadBridge.shared.endSession()
        UIApplication.shared.isIdleTimerDisabled = AppSettings.shared.keepAwake

        recordFinishedSession()

        self.startedAt = nil
        launchRequestedAt = nil
        accumulatedPlaytime = 0
        game = nil
        needsSignIn = false
        resolution = ""
        stats = nil
        notice = nil
        phase = .idle
    }

    /// Asked for by the explicit controller shortcut.
    func requestOverlay() { overlayRequest &+= 1 }

    /// Deliberately end the console session instead of just disconnecting.
    func quitGame() {
        if deferForClip({ [weak self] in self?.quitGame() }) { return }
        nativeSession?.stop(quit: true)
        exit()
    }

    /// Says the connection cannot hold the quality, once per session.
    ///
    /// It does not claim to have fixed it. The bitrate ceiling is written
    /// into the session description when the connection is negotiated, so
    /// nothing set during a session changes what is being sent — an earlier
    /// build wrote the preference mid-stream and reported success, which was
    /// simply untrue. Lowering it for real needs a reconnect.
    func reduceQuality(reason: String) {
        guard !reducedQuality else { return }
        reducedQuality = true
        log.warn("stream", "the stream is struggling: \(reason)")
        let cap = AppSettings.shared.maxBitrateMbps
        show(notice: cap > 0
             ? "The connection is struggling because \(reason). Reconnect to apply "
                + "your \(cap) Mbps limit, or lower it in Settings."
             : "The connection is struggling because \(reason). Setting a bitrate "
                + "limit in Settings and reconnecting would steady it.")
    }

    /// Ten seconds of genuinely bad numbers, not one unlucky sample.
    ///
    /// The lost packets are counted by the connection for the whole session,
    /// so the total says nothing about how the connection is doing *now*:
    /// a session that lost forty packets in its first minute was told its
    /// connection was bad for the rest of its life. Compare rates across
    /// the different intervals used with the HUD open and closed.
    private func considerReducingQuality(for value: StreamStats) {
        guard AppSettings.shared.adaptiveQuality, !reducedQuality else { return }
        let lostNow: Int
        if value.sampleSeconds == 0 { poorSince = nil }
        if value.sampleSeconds > 0, let previous = lastPacketsLost, value.packetsLost >= previous {
            lostNow = value.packetsLost - previous
        } else {
            // The count went backwards - the connection was replaced - so
            // this reading says nothing about the old one.
            lostNow = 0
        }
        lastPacketsLost = value.packetsLost
        // A deliberately selected 30 FPS stream is not a network fault.
        let bad = value.rttMs > 140 || Double(lostNow) > 8 * max(1, value.sampleSeconds)
        guard bad else {
            poorSince = nil
            return
        }
        let since = poorSince ?? Date()
        poorSince = since
        guard Date().timeIntervalSince(since) >= 10 else { return }
        reduceQuality(reason: "the connection could not hold the quality")
    }

    /// Rejoins after a drop, backing off and giving up rather than looping.
    func connectionLost(_ detail: String) {
        guard !clipTransitionPending, reconnectTask == nil else { return }
        if phase != .playing {
            guard case .connecting = phase, reconnectAttempts > 0 else { return }
        }
        pausePlayClock()
        guard AppSettings.shared.autoReconnect, reconnectAttempts < 3 else {
            phase = .failed(detail.isEmpty ? "The stream was interrupted." : detail)
            return
        }
        reconnectAttempts += 1
        let wait = Double(reconnectAttempts) * 2
        log.warn("stream", "connection lost (\(detail)); reconnecting in \(Int(wait))s "
                 + "(attempt \(reconnectAttempts) of 3)")
        phase = .connecting("Reconnecting… attempt \(reconnectAttempts) of 3")
        let generation = sessionGeneration
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.sessionGeneration == generation,
                      !Task.isCancelled, case .connecting = self.phase else { return }
                self.reconnectTask = nil
                guard AppSettings.shared.autoReconnect else {
                    self.phase = .failed("Automatic reconnection is off. You can retry manually.")
                    self.log.info("stream", "scheduled reconnect skipped because auto-reconnect was turned off")
                    return
                }
                self.retry(resettingBudget: false)
            }
        }
    }

    /// Peek until Xbox confirms playback. Failure, cancellation and app
    /// termination leave the persisted queue untouched, even across retries.
    func playNextInQueue() {
        if deferForClip({ [weak self] in self?.playNextInQueue() }) { return }
        guard let next = LibraryStore.shared.queue.first else { return }
        log.info("stream", "moving on to \(next.title) (\(next.id))")
        launch(next, on: nil)
    }

    private func resetConnectionState() {
        stats = nil
        resolution = ""
        poorSince = nil
        reducedQuality = false
        lastPacketsLost = nil
    }

    private func resetSessionMetrics() {
        resetConnectionState()
        sampledSeconds = 0
        fpsTotal = 0
        rttTotal = 0
        bitrateTotal = 0
        reconnectAttempts = 0
    }

    /// Writes the session that just finished into Activity, if it was long
    /// enough to count as one.
    private func recordFinishedSession() {
        guard let game, let startedAt else { return }
        let seconds = elapsedTime(at: Date())
        // Anything shorter than this is a mis-tap, not a play session.
        guard seconds >= 15 else { return }
        func average(_ total: Double) -> Int {
            sampledSeconds > 0 ? Int((total / sampledSeconds).rounded()) : 0
        }
        LibraryStore.shared.record(
            PlayRecord(gameID: game.id, title: game.title,
                       startedAt: startedAt, seconds: seconds,
                       averageFPS: average(fpsTotal),
                       averageLatencyMs: average(rttTotal),
                       averageBitrateKbps: average(bitrateTotal))
        )
        log.info("stream", "session ended after \(Int(seconds))s")
    }

    // MARK: - Native stream events

    func show(notice text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            await MainActor.run { self?.notice = nil }
        }
    }

    func statsUpdated(_ value: StreamStats) {
        if stats != value { stats = value }
        if phase == .playing {
            // The first report establishes a baseline. Later snapshots
            // represent real time, irrespective of the HUD sampling rate.
            sampledSeconds += value.sampleSeconds
            fpsTotal += Double(value.fps) * value.sampleSeconds
            rttTotal += Double(value.rttMs) * value.sampleSeconds
            bitrateTotal += Double(value.bitrateKbps) * value.sampleSeconds
            considerReducingQuality(for: value)
        }
        if !value.resolution.isEmpty, resolution != value.resolution {
            resolution = value.resolution
        }
    }

    @Published var showsStatistics = false

    func pressGuide() { nativeSession?.perform("Guide") }

    func streamStarted(width: Int, height: Int) {
        guard !clipTransitionPending, case .connecting = phase, reconnectTask == nil,
              width > 0, height > 0 else { return }
        watchdog?.cancel()
        watchdog = nil
        resolution = "\(width)×\(height)"
        if startedAt == nil, let game {
            startedAt = Date()
            LibraryStore.shared.noteLaunch(game)
            if LibraryStore.shared.isQueued(game) { LibraryStore.shared.removeFromQueue(game) }
        }
        playingSince = Date()
        reconnectAttempts = 0
        phase = .playing
        log.info("stream", "playing\(resolution.isEmpty ? "" : " at \(resolution)")")
    }

    func streamFailed(message: String) {
        guard !clipTransitionPending else { return }
        nativeSession?.stop()
        // Losing a stream that was running is a disconnection, not a failed
        // launch, and it is the case worth rejoining automatically.
        if phase == .playing {
            connectionLost(message.trimmingCharacters(in: .whitespacesAndNewlines))
            return
        }
        // Ignore duplicate errors from a previous peer during the backoff.
        guard case .connecting = phase, reconnectTask == nil else { return }
        watchdog?.cancel()
        watchdog = nil
        let detail = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if reconnectAttempts > 0, AppSettings.shared.autoReconnect, reconnectAttempts < 3 {
            connectionLost(detail)
            return
        }
        UIApplication.shared.isIdleTimerDisabled = AppSettings.shared.keepAwake
        phase = .failed(detail.isEmpty ? "The stream could not be started." : detail)
        log.warn("stream", "failed: \(detail)")
    }

    /// A stream that never produces a picture should say so rather than
    /// spinning indefinitely.
    private func startWatchdog() {
        let now = Date()
        launchDeadline = now.addingTimeInterval(75)
        maximumLaunchDeadline = now.addingTimeInterval(30 * 60)
        scheduleWatchdog()
    }

    /// A service-reported queue is not a stalled launch. Extend the deadline
    /// only for a positive wait from the current stream, with a hard bound.
    func reportQueueWait(seconds: Int) {
        guard case .connecting = phase, reconnectTask == nil, seconds >= 0 else { return }
        guard seconds > 0, let deadline = launchDeadline, let maximum = maximumLaunchDeadline else { return }
        let proposed = min(maximum, Date().addingTimeInterval(Double(min(seconds, 1800)) + 75))
        guard proposed > deadline else { return }
        launchDeadline = proposed
        scheduleWatchdog()
    }

    private func scheduleWatchdog() {
        watchdog?.cancel()
        guard let deadline = launchDeadline else { return }
        let generation = sessionGeneration
        watchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
            guard !Task.isCancelled, let self, self.sessionGeneration == generation else { return }
            guard case .connecting = self.phase else { return }
            self.streamFailed(
                message: "Xbox did not start the stream. This usually means the service is busy, "
                + "or the game is not available in your region."
            )
            self.log.warn("stream", "watchdog timed out")
        }
    }
}
