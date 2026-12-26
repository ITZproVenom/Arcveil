import UIKit
import Combine

extension XboxStreamingAPI {
    static func native(_ login: NativeLogin, _ region: NativeRegion) -> XboxStreamingAPI {
        let info: [String:Any] = [
            "appInfo": ["env": ["clientAppId":"com.arcveil.app", "clientAppType":"native",
                                "clientAppVersion":AppInfo.shortVersion, "clientSdkVersion":"1.0",
                                "httpEnvironment":"prod", "sdkInstallId":UUID().uuidString]],
            "dev": ["os": ["name":"iOS", "ver":UIDevice.current.systemVersion, "platform":"mobile"] as [String:Any],
                    "hw": ["make":"Apple", "model": UIDevice.current.model, "sdktype":"native"]]
        ]
        let data = try? JSONSerialization.data(withJSONObject: info, options: .withoutEscapingSlashes)
        return XboxStreamingAPI(login: login, region: region, device: String(decoding: data ?? Data(), as: UTF8.self),
                                send: CloudHTTPS.send)
    }
}

/// Owned by one coordinator launch generation. Reconnect always makes a new
/// peer and renderer. Nothing can route a late frame into the next game.
@MainActor
final class NativeStreamSession: ObservableObject {
    let renderer = NativeVideoRenderer()
    private let prefs = NativePreferences.shared
    private let settings = AppSettings.shared
    private let game: Game
    private let regionName: String
    private var peer: NativePeer?
    private var api: XboxStreamingAPI?
    private var launch: Task<Void,Never>?
    private var micTask: Task<Void,Never>?
    private var open = true
    private var started = false
    private var lastQualityRequest = Date.distantPast
    private var input: NativeInput?
    private var offerProfile = ""
    private var offerHEVC = false
    private var offerBitrate = 0
    private var owner: StreamCoordinator { .shared }
    @Published private(set) var consoleIssue: ConsoleAuthorizationError?
    @Published var color = "Waiting for video"
    @Published var status = "Checking cloud access…"
    @Published var queueSeconds: Int?
    @Published var muted = false
    @Published var micOn = false
    @Published var hideVideo = false
    @Published var dialog: NativeDialog?
    @Published var menuOpen = false
    @Published var editingPad = false
    @Published var micBusy = false

    init(game: Game, regionName: String) {
        self.game = game
        self.regionName = regionName
        prefs.select(game.id)
    }

    func start() {
        guard launch == nil else { return }
        guard renderer.available else { fail("Metal rendering is unavailable on this device."); return }
        launch = Task { [weak self] in
            guard let self else { return }
            do {
                do { try await self.connect(force: false) }
                catch CloudFailure.unauthorized where !self.started {
                    try Task.checkCancellation()
                    self.peer?.close()
                    self.peer = nil
                    await self.api?.stop()
                    try Task.checkCancellation()
                    try await self.connect(force: true)
                }
            } catch is CancellationError {
                return
            } catch let issue as ConsoleAuthorizationError {
                guard self.open, !Task.isCancelled else { return }
                self.consoleIssue = issue
                self.owner.nativeConsoleBlocked(self, issue)
            } catch NativeAuthError.signInRequired {
                if self.open { self.owner.nativeNeedsLogin(self) }
            } catch CloudFailure.unauthorized {
                if self.open { self.owner.nativeNeedsLogin(self) }
            } catch {
                guard !Task.isCancelled else { return }
                self.fail((error as? NativeAuthError)?.errorDescription ?? (error as? CloudFailure)?.errorDescription
                          ?? "The native connection could not be established.")
            }
        }
    }

    private func connect(force: Bool) async throws {
        let login = try await XboxAuth.shared.streamingLogin(force: force)
        try Task.checkCancellation()
        let name = regionName.isEmpty ? prefs.config.region : regionName
        let region = try login.region(named: name)
        let api = XboxStreamingAPI.native(login, region)
        self.api = api
        status = "Finding \(game.title) in \(region.name)…"
        let title: NativeCloudTitle
        if let cached = NativeGameCards.shared.title(game, in: region.name) { title = cached }
        else {
            let titles = try await api.titles()
            guard let match = titles.first(where: { game.matches(id: $0.productID) }) else {
                throw CloudFailure.title
            }
            title = match
        }
        try Task.checkCancellation()
        prefs.select(game.id, xbox: title.xboxTitleID)
        api.onStage = { [weak self] in self?.status = $0 }
        api.onQueue = { [weak self] seconds in
            guard let self, self.open else { return }
            self.queueSeconds = seconds
            if let seconds { CloudServers.shared.recordWait(seconds: seconds, for: region.name) }
            self.owner.reportQueueWait(seconds: seconds ?? 1800)
        }
        status = "Preparing your cloud console…"
        let locale = prefs.config.locale == "default" ? Locale.preferredLanguages.first ?? "en-US" : prefs.config.locale
        try await api.start(titleID: title.titleID, locale: locale) { try await XboxAuth.shared.transferToken() }
        try Task.checkCancellation()
        queueSeconds = nil
        status = "Connecting video and controls…"
        let peer = try NativePeer(renderer: renderer)
        self.peer = peer
        peer.quality = settings.effectiveQuality.betterXCloudValue
        peer.preferIPv6 = prefs.config.ipv6
        offerProfile = prefs.config.profile
        offerHEVC = settings.preferHEVC
        offerBitrate = max(0,min(50,settings.effectiveBitrateMbps)) * 1000
        let input = NativeInput(peer, title: title) { [weak self] action in self?.perform(action) }
        self.input = input
        renderer.onColor = { [weak self] info in self?.color = info }
        peer.onPlaying = { [weak self, weak peer] width, height in
            guard let self, let peer, self.peer === peer, self.open else { return }
            self.started = true
            self.owner.streamStarted(width: width, height: height)
            self.owner.showsStatistics = self.prefs.options.hud
            if self.prefs.config.microphone { self.toggleMic() }
        }
        peer.onRumble = { [weak input] in input?.vibrate($0) }
        peer.onFailure = { [weak self, weak peer] error in
            // Avoid closing the transport synchronously inside a send callback.
            Task { @MainActor in
                guard let self, let peer, self.peer === peer else { return }
                self.fail(error)
            }
        }
        peer.onStats = { [weak self, weak peer] stats in
            guard let self, let peer, self.peer === peer, self.open else { return }
            self.owner.statsUpdated(stats)
            let requested = peer.quality == "720p" ? 720 : peer.quality == "auto" ? 0 : 1080
            if self.prefs.config.maintainResolution, stats.height < requested,
               Date().timeIntervalSince(self.lastQualityRequest) > 15 {
                self.lastQualityRequest = Date()
                peer.requestResolution()
            }
        }
        peer.onTitle = { [weak self] id in
            guard let self, self.open else { return }
            self.prefs.select(self.game.id, xbox: id)
        }
        peer.onDialog = { [weak self] in self?.dialog = $0 }
        apply()
        GamepadBridge.shared.attachNative(input)
        try await peer.negotiate(api, preferHEVC: offerHEVC, bitrateKbps: offerBitrate, profile: offerProfile)
        try Task.checkCancellation()
        status = "Waiting for the first frame…"
        try await api.keepAlive()
    }

    func apply() {
        let options = prefs.options
        renderer.update(options.picture)
        peer?.setVolume(muted ? 0 : min(options.gain, prefs.config.booster ? 600 : 100))
        input?.update(force: true)
        GamepadBridge.shared.syncTouchControls()
    }

    func perform(_ command: String) {
        guard open, started else { return }
        switch command {
        case "Menu": menuOpen.toggle()
        case "Statistics": owner.showsStatistics.toggle()
        case "Screenshot":
            Task {
                let result = await StreamCapture.capture()
                if open { owner.show(notice: result.message) }
            }
        case "Keyboard": input?.toggleKeyboard()
        case "Guide": peer?.guide()
        case "Mute": muted.toggle(); apply()
        case "Volume up", "Volume down":
            let newLevel = prefs.options.gain + (command == "Volume up" ? 5 : -5)
            prefs.options.gain = max(0,min(prefs.config.booster ? 600 : 100,newLevel))
            muted = false
            apply()
        case "Microphone": toggleMic()
        case "Video": hideVideo.toggle()
        default: break
        }
    }

    func answer(_ id: String, _ index: Int) { peer?.answer(id: id, choice: index); dialog = nil }

    private func toggleMic() {
        guard open, !micBusy, let peer, let api else { return }
        micBusy = true
        micTask = Task { [weak self] in
            guard let self else { return }
            defer { self.micBusy = false }
            do {
                let enabled = try await peer.setMic(!self.micOn)
                if enabled {
                    try await peer.negotiate(api, preferHEVC: self.offerHEVC, bitrateKbps: self.offerBitrate,
                                             profile: self.offerProfile, chatOnly: true)
                }
                self.micOn = enabled
            } catch {
                _ = try? await peer.setMic(false)
                if self.open { self.owner.show(notice: "Microphone unavailable. Check permission and Xbox chat support.") }
                self.micOn = false
            }
        }
    }

    private func fail(_ reason: String) {
        guard open, owner.nativeSession === self else { return }
        owner.nativeFailure(self, reason)
    }

    func stop(quit: Bool = false) {
        guard open else { return }
        open = false
        launch?.cancel()
        launch = nil
        micTask?.cancel()
        renderer.onColor = nil
        GamepadBridge.shared.attachNative(nil)
        input = nil
        prefs.select("")
        peer?.close()
        peer = nil
        if let api, quit || !started { Task { await api.stop() } }
        self.api = nil
    }
}
