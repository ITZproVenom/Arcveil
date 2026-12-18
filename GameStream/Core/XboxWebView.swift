import SwiftUI
import WebKit

/// The one webview type in the app, specialised by role.
///
/// Every role shares `WKWebsiteDataStore.default()`, which is what actually
/// carries the session between signing in, browsing and streaming. What
/// differs is the JavaScript each role injects, and that separation is
/// deliberate: the sign-in page gets nothing at all, so no GameStream script
/// can interfere with Microsoft's login, and the browser no longer inherits
/// the player's chrome-hiding CSS.
struct XboxWebView: UIViewRepresentable {
    enum Role: Equatable {
        /// Microsoft's hosted login. Nothing is injected here.
        case signIn
        /// Plain xbox.com browsing.
        case browse
        /// A Cloud Gaming search page whose rendered results are returned to the
        /// native Search UI.
        case searchResults
        /// Xbox's own cloud home, read for the titles it lists. The Game Pass
        /// feed the app uses leaves out anything outside the subscription.
        case cloudCatalogue
        /// A game launch page, with the player scripts and rumble bridge.
        case stream
    }

    let role: Role
    let url: URL
    /// Bumping this reloads the page without recreating the webview.
    var reloadToken: Int = 0
    /// Receives native models extracted from Xbox's rendered search results.
    var onSearchResults: ((URL, [Game], String, String) -> Void)? = nil
    /// Receives the titles Xbox's own cloud pages list.
    var onCloudCatalogue: (([Game]) -> Void)? = nil
    var onMicrosoftLanding: (() -> Void)? = nil

    @MainActor
    final class Registry {
        static let shared = Registry()
        static let settingsWorld = WKContentWorld.world(name: "Arcveil.BetterXCloud")

        // This channel exists only in our isolated settings world. Xbox
        // scripts and embedded frames cannot use the native preferences API.
        static func bindSettings(_ coordinator: Coordinator?, to controller: WKUserContentController) {
            controller.removeScriptMessageHandler(forName: "arcveilSettings", contentWorld: settingsWorld)
            if let coordinator, !StreamCoordinator.shared.usesLegacyBetterXCloud {
                controller.add(coordinator, contentWorld: settingsWorld, name: "arcveilSettings")
            }
        }

        static func playerStyle(_ prefs: AppSettings) -> String {
            guard prefs.matchStreamStyle else { return "" }
            let animate = !UIAccessibility.isReduceMotionEnabled && !ProcessInfo.processInfo.isLowPowerModeEnabled
                && (UserDefaults.standard.string(forKey: "appearance.interfaceMotion") ?? "full") == "full"
            return MenuTheme.selected().playerCSS(accentRGB: prefs.accent.rgbTriple, animated: animate)
        }

        func togglePlayerSettings(session: Int, stats: StreamStats?, showingStats: Bool) async -> String? {
            guard let view = streamView, view.url?.scheme == "https", view.url?.host == "play.xbox.com",
                  let source = BetterXCloud.shared.cachedScript,
                  let script = BetterXCloudPlayer.makeScript(verified: source) else { return nil }
            let prefs = AppSettings.shared
            let config: [String: Any] = [
                "session": session, "enabled": prefs.enhancerEnabled,
                "menuCSS": Self.playerStyle(prefs),
                "video.processing.sharpness": prefs.sharpness, "video.contrast": prefs.contrast,
                "video.saturation": prefs.saturation, "video.brightness": prefs.brightness,
                "touch": GamepadBridge.shared.virtualControlsEnabled,
                "rumble": prefs.rumbleEnabled, "intensity": Int((prefs.rumbleIntensity * 100).rounded()),
                "left": prefs.invertLeftStick, "right": prefs.invertRightStick, "stats": showingStats,
                "metrics": stats.map { "\($0.resolution) · \($0.codec) · \($0.fps) fps · \($0.rttMs) ms" } ?? "Waiting for stream data"
            ]
            do {
                return try await view.callAsyncJavaScript(script, arguments: ["config": config],
                                                          in: nil, contentWorld: Self.settingsWorld) as? String
            } catch {
                AppLog.shared.warn("betterxcloud", "player settings failed: \(error.localizedDescription)")
                return nil
            }
        }
        /// The player webview outlives any single presentation so dismissing a
        /// sheet cannot tear down a live stream and force a reconnect.
        var streamView: WKWebView?
        private init() {}

        /// Runs a snippet inside the live player page.
        ///
        /// The native HUD needs to press controls that belong to the site, and
        /// this is the only handle on that webview once it is on screen.
        func run(_ javaScript: String) {
            guard let view = streamView else {
                // Silence here is indistinguishable from a button that did
                // nothing, so say so.
                AppLog.shared.warn("stream", "no player page is attached; the command was dropped")
                return
            }
            view.evaluateJavaScript(javaScript) { result, error in
                if let error {
                    AppLog.shared.warn("stream", "command failed: \(error.localizedDescription)")
                } else if let text = result as? String, !text.isEmpty {
                    AppLog.shared.debug("stream", text)
                }
            }
        }

        /// Schedule a single purge on the verified legacy origin before its
        /// script boots. Do not clear unrelated storage or race a live page.
        func purgeBetterXCloudStorage() {
            UserDefaults.standard.set(UUID().uuidString, forKey: "betterXCloud.purgeToken")
            UserDefaults.standard.removeObject(forKey: "betterXCloud.purgePending")
        }

        /// Runs a snippet and hands back what it evaluated to.
        func evaluate(_ javaScript: String, completion: @escaping (String) -> Void) {
            guard let view = streamView else { return completion("") }
            view.evaluateJavaScript(javaScript) { result, _ in
                completion((result as? String) ?? "")
            }
        }

        /// Awaits an async snippet and hands back its resolved value.
        func evaluateAsync(_ javaScript: String) async -> Any? {
            guard let view = streamView else { return nil }
            do {
                return try await view.callAsyncJavaScript(javaScript, contentWorld: .page)
            } catch {
                AppLog.shared.warn("stream", "async page command failed: \(error.localizedDescription)")
                return nil
            }
        }

        /// Ends the session for real.
        ///
        /// Because the player webview is deliberately kept alive between
        /// presentations, leaving the stream is the only point at which it can
        /// be stopped. Without this the page keeps running after exit, still
        /// holding the Xbox session open and still pulling video.
        func release() {
            guard let view = streamView else { return }
            streamView = nil
            view.navigationDelegate = nil
            view.stopLoading()
            view.uiDelegate = nil
            // Navigating away tears down the page's WebRTC session; simply
            // dropping the reference does not, and the audio can outlive it.
            let controller = view.configuration.userContentController
            controller.removeAllUserScripts()
            controller.removeScriptMessageHandler(forName: "gamestream")
            Self.bindSettings(nil, to: controller)
            view.loadHTMLString("", baseURL: nil)
            view.removeFromSuperview()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(role: role, onSearchResults: onSearchResults,
                    onCloudCatalogue: onCloudCatalogue)
    }

    func makeUIView(context: Context) -> WKWebView {
        if role == .stream, let existing = Registry.shared.streamView {
            existing.navigationDelegate = context.coordinator
            existing.uiDelegate = context.coordinator
            context.coordinator.attach(to: existing)
            // Compare updates to the requested URL, not a localized redirect.
            context.coordinator.loadedURL = url
            context.coordinator.reloadToken = reloadToken
            // Reattach messages to the current coordinator without interrupting a live page.
            let controller = existing.configuration.userContentController
            controller.removeScriptMessageHandler(forName: "gamestream")
            controller.add(context.coordinator, name: "gamestream")
            Registry.bindSettings(context.coordinator, to: controller)
            if existing.url == nil { loadStream(existing, coordinator: context.coordinator) }
            return existing
        }

        let configuration = XboxAuth.makeConfiguration()
        context.coordinator.onMicrosoftLanding = onMicrosoftLanding
        if role != .stream && role != .signIn {
            install(scripts: context.coordinator, into: configuration.userContentController)
        }

        let webView = WKWebView(frame: .zero, configuration: configuration)
        // The stream player must look like a desktop PC browser: on an iOS
        // UA the site demands the home-screen PWA (navigator.standalone) and
        // bounces the launch to the store page. Every other role keeps the
        // phone's own user agent.
        webView.customUserAgent = role == .stream ? XboxAuth.desktopUserAgent : nil
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = role != .stream
        // The game fills an opaque black surface. Let WebKit composite
        // video without blending an unnecessary transparent page layer.
        webView.isOpaque = true
        webView.backgroundColor = role == .stream ? .black : nil
        webView.scrollView.backgroundColor = role == .stream ? .black : nil

        if role == .stream {
            webView.underPageBackgroundColor = .black
            webView.scrollView.bounces = false
            webView.scrollView.contentInsetAdjustmentBehavior = .never
            Registry.shared.streamView = webView
            // The page needs to hear about the controller as it is used, so
            // the mirroring starts with the page and stops with it.
            GamepadBridge.shared.attach()

            // Every touch on the game belongs to Xbox. A global double-tap
            // recognizer reopened the native HUD during rapid gameplay taps.
            // StreamView's dedicated menu handle and the controller shortcut
            // provide access without interpreting gameplay touches.
        }

        context.coordinator.attach(to: webView)
        context.coordinator.loadedURL = url
        context.coordinator.reloadToken = reloadToken
        if role == .stream {
            loadStream(webView, coordinator: context.coordinator)
        } else {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onMicrosoftLanding = onMicrosoftLanding
        context.coordinator.onSearchResults = onSearchResults
        context.coordinator.onCloudCatalogue = onCloudCatalogue
        let addressChanged = context.coordinator.loadedURL != url
        let tokenChanged = context.coordinator.reloadToken != reloadToken
        guard addressChanged || tokenChanged else { return }
        context.coordinator.loadedURL = url
        context.coordinator.reloadToken = reloadToken
        if role == .stream {
            loadStream(webView, coordinator: context.coordinator)
        } else if addressChanged {
            webView.load(URLRequest(url: url))
        } else {
            webView.reload()
        }
    }

    /// Refresh before the first legacy document, not after its scripts have run.
    /// Rebuild the user-script list at each explicit launch/reconnect.
    @MainActor
    private func loadStream(_ webView: WKWebView, coordinator: Coordinator) {
        let generation = coordinator.reloadToken
        let requestURL = url
        let requiresLegacy = StreamCoordinator.shared.usesLegacyBetterXCloud && requestURL.host == "www.xbox.com"
        let needsScript = requiresLegacy && BetterXCloud.shared.cachedScript == nil
        Task { @MainActor in
            if needsScript { await BetterXCloud.shared.refreshIfNeeded() }
            guard Registry.shared.streamView === webView,
                  webView.navigationDelegate === coordinator,
                  coordinator.reloadToken == generation,
                  coordinator.loadedURL == requestURL,
                  case .connecting = StreamCoordinator.shared.phase else { return }
            if requiresLegacy && BetterXCloud.shared.cachedScript == nil {
                AppLog.shared.warn("betterxcloud", "verified script unavailable; legacy launch stopped before navigation")
                StreamCoordinator.shared.legacyUnavailable()
                return
            }
            coordinator.legacyRoute = LegacyXboxRoute()
            let controller = webView.configuration.userContentController
            controller.removeAllUserScripts()
            controller.removeScriptMessageHandler(forName: "gamestream")
            install(scripts: coordinator, into: controller)
            webView.load(URLRequest(url: requestURL))
        }
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        // The player webview is intentionally kept alive between presentations.
        if coordinator.role != .stream {
            coordinator.closePopups()
            webView.stopLoading()
            webView.navigationDelegate = nil
            coordinator.onSearchResults = nil
            coordinator.onCloudCatalogue = nil
            webView.uiDelegate = nil
            let controller = webView.configuration.userContentController
            controller.removeAllUserScripts()
            controller.removeScriptMessageHandler(forName: "gamestream")
        }
    }

    @MainActor
    private func install(scripts coordinator: Coordinator, into controller: WKUserContentController) {
        controller.add(coordinator, name: "gamestream")

        // Every role reports navigation so the app can follow SPA routing.
        controller.addUserScript(WKUserScript(source: WebScripts.navigationBridgeJS,
                                              injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: true))

        // The cloud servers, the chosen one and the client the app says it
        // is. This has to be in place before the page signs in, because the
        // sign-in answer is what says which servers exist and what the
        // session is created against.
        //
        // It goes into every page that talks to Xbox, not just the player:
        // the list has to be known before a game is started, or the picker
        // has nothing to show the first time it is asked for.
        if role != .signIn {
            controller.addUserScript(WKUserScript(source: WebScripts.cloudServersJS,
                                                  injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: true))
            if role == .stream, let data = try? JSONEncoder().encode(CloudServers.shared.chosen),
               let choice = String(data: data, encoding: .utf8) {
                controller.addUserScript(WKUserScript(
                    source: "window.__gsSetCloudChoice && window.__gsSetCloudChoice(\(choice));",
                    injectionTime: .atDocumentStart, forMainFrameOnly: true))
            }
        }

        if role == .searchResults {
            controller.addUserScript(WKUserScript(source: WebScripts.cloudCardReaderJS + "\n" + WebScripts.xboxSearchResultsJS,
                                                  injectionTime: .atDocumentEnd,
                                                  forMainFrameOnly: true))
            return
        }

        if role == .cloudCatalogue {
            controller.addUserScript(WKUserScript(source: WebScripts.cloudCardReaderJS + "\n" + WebScripts.cloudCatalogueJS,
                                                  injectionTime: .atDocumentEnd,
                                                  forMainFrameOnly: true))
            return
        }
        guard role == .stream else { return }
        Registry.bindSettings(coordinator, to: controller)

        // The PWA spoof must land before any page script reads
        // navigator.standalone, so it goes in first, at document start.
        controller.addUserScript(WKUserScript(source: WebScripts.pwaStandaloneJS,
                                              injectionTime: .atDocumentStart,
                                              forMainFrameOnly: true))
        // The app's own setting is read here, so the session can be asked
        // for HEVC: the site's own "enableHevc" switch lives in the same
        // configuration the app already patches. The bitrate is written
        // into the session description, which is the only place it is decided.
        controller.addUserScript(WKUserScript(
            source: "window.__gsPreferHEVC = \(AppSettings.shared.preferHEVC ? "true" : "false");",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true))
        // The rumble bridge must wrap createDataChannel before the page opens
        // its WebRTC session, so it has to run at document start.
        let settings = AppSettings.shared
        if settings.muteLaunchAds {
            controller.addUserScript(WKUserScript(source: WebScripts.launchAudioJS,
                                                  injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: true))
        }
        // The page has to be able to find a gamepad, and WKWebView cannot
        // show it the real one, so the bridge goes in before anything else
        // looks for a pad.
        controller.addUserScript(WKUserScript(source: WebScripts.gamepadBridgeJS,
                                              injectionTime: .atDocumentStart,
                                              forMainFrameOnly: true))
        controller.addUserScript(WKUserScript(
            source: "window.__gsRumbleMode = \"\(settings.rumbleEnabled ? "page" : "off")\";"
                + "window.__gsRumbleScale = \(settings.rumbleIntensity);",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false))
        controller.addUserScript(WKUserScript(source: RumbleBridge.javaScript,
                                              injectionTime: .atDocumentStart,
                                              forMainFrameOnly: false))
        // GameStream's own enhancement layer wraps RTCPeerConnection, so like
        // the rumble bridge it has to be in place before the page builds one.
        controller.addUserScript(WKUserScript(
            source: StreamEnhancer.script(settings.enhancerConfiguration()),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true))
        // Only one session mutator per document. The native configuration
        // shim below remains available if the pinned player can't start.
        let usePlay = !StreamCoordinator.shared.usesLegacyBetterXCloud
            && !StreamCoordinator.shared.nativePlayerOnly
        if usePlay, let source = BetterXCloud.playScript {
            let prefs = WebScripts.betterXCloudPrefsJS(
                global: settings.betterXCloudGlobalPreferences(),
                stream: settings.betterXCloudStreamPreferences())
            controller.addUserScript(WKUserScript(
                source: WebScripts.playBootstrap(source, preferences: prefs, generation: coordinator.reloadToken),
                injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        if !StreamCoordinator.shared.usesLegacyBetterXCloud {
            controller.addUserScript(WKUserScript(
                source: "window.__gsWantTouch = "
                    + (settings.touchControls == .everyGame ? "true" : "false") + ";",
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true))
            controller.addUserScript(WKUserScript(source: WebScripts.touchInputJS,
                                                  injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: true))
        }
        // Upstream Better xCloud runs only on the explicitly selected legacy
        // player. Keep it isolated from the native enhancement path.
        if StreamCoordinator.shared.usesLegacyBetterXCloud {
            controller.addUserScript(WKUserScript(source: "window.__arcveilBxGeneration = \(coordinator.reloadToken);\n" + WebScripts.betterXCloudScopeJS,
                injectionTime: .atDocumentStart, forMainFrameOnly: true))
            let defaults = UserDefaults.standard
            if defaults.bool(forKey: "betterXCloud.purgePending"),
               defaults.string(forKey: "betterXCloud.purgeToken") == nil {
                defaults.set(UUID().uuidString, forKey: "betterXCloud.purgeToken")
                defaults.removeObject(forKey: "betterXCloud.purgePending")
            }
            if let token = defaults.string(forKey: "betterXCloud.purgeToken"),
               let uuid = UUID(uuidString: token) {
                let source = "window.__arcveilBxPurgeToken = '\(uuid.uuidString)';\n"
                    + WebScripts.betterXCloudPurgeOnceJS
                controller.addUserScript(WKUserScript(source: source,
                                                      injectionTime: .atDocumentStart,
                                                      forMainFrameOnly: true))
            }
            controller.addUserScript(WKUserScript(source: WebScripts.betterXCloudPrefsJS(
                global: settings.betterXCloudGlobalPreferences(),
                stream: settings.betterXCloudStreamPreferences()),
                injectionTime: .atDocumentStart, forMainFrameOnly: true))
            if let script = BetterXCloud.shared.cachedScript,
               let guarded = WebScripts.legacyBootstrap(script) {
                controller.addUserScript(WKUserScript(source: guarded,
                    injectionTime: .atDocumentStart, forMainFrameOnly: true))
            } else {
                AppLog.shared.warn("betterxcloud", "verified userscript unavailable for legacy navigation")
            }
        }
        // The skin has to land after Better xCloud's own stylesheet, so it
        // goes in at document end like the rest of the page dressing.
        if usePlay || StreamCoordinator.shared.usesLegacyBetterXCloud {
            controller.addUserScript(WKUserScript(source: WebScripts.arcveilBxBridgeJS,
                injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        if (usePlay || StreamCoordinator.shared.usesLegacyBetterXCloud) && settings.matchStreamStyle {
            controller.addUserScript(WKUserScript(
                source: WebScripts.betterXCloudSkinJS(css: Registry.playerStyle(settings)),
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true))
        }

        for source in [WebScripts.streamStateJS, WebScripts.streamChromeJS,
                       WebScripts.streamStatsJS, WebScripts.streamCommandsJS,
                       WebScripts.captureJS, WebScripts.clipJS,
                       WebScripts.pageSignalsJS] {
            controller.addUserScript(WKUserScript(source: source,
                                                  injectionTime: .atDocumentEnd,
                                                  forMainFrameOnly: true))
        }
        // The auto-start script presses Xbox's own "Play with cloud" button
        // and answers the controller gate. With the setting off, the app
        // does none of that: the player presses Play on the page instead,
        // which is why the page is shown when the setting is off.
        if AppSettings.shared.autoStart {
            controller.addUserScript(WKUserScript(source: WebScripts.autoStartJS,
                                                  injectionTime: .atDocumentEnd,
                                                  forMainFrameOnly: true))
        }
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {

        /// The last page signals written to the log. The page reports itself
        /// every two seconds, and a stream that runs for an hour would
        /// otherwise write the same five lines over and over.
        private var lastPageSignals = ""

        let role: Role
        var onSearchResults: ((URL, [Game], String, String) -> Void)?
        var onCloudCatalogue: (([Game]) -> Void)?
        var onMicrosoftLanding: (() -> Void)?
        var loadedURL: URL?
        var reloadToken = 0
        var legacyRoute = LegacyXboxRoute()
        private weak var webView: WKWebView?
        private var activeNavigation: ObjectIdentifier?
        private var navigationReloadToken = 0
        private var signInPopups: [WKWebView] = []
        private let log = AppLog.shared

        init(role: Role, onSearchResults: ((URL, [Game], String, String) -> Void)? = nil,
             onCloudCatalogue: (([Game]) -> Void)? = nil) {
            self.role = role
            self.onSearchResults = onSearchResults
            self.onCloudCatalogue = onCloudCatalogue
        }

        func attach(to webView: WKWebView) {
            self.webView = webView
        }

        func closePopups() {
            for popup in signInPopups {
                popup.stopLoading()
                popup.navigationDelegate = nil
                popup.uiDelegate = nil
                popup.removeFromSuperview()
            }
            signInPopups.removeAll()
        }

        // MARK: Messages from the page

        // WKScriptMessage is main-actor state, so read it there rather than
        // reaching into it from a nonisolated context.
        @MainActor
        func userContentController(_ controller: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any],
                  let type = body["type"] as? String,
                  message.frameInfo.isMainFrame else { return }
            if role == .stream {
                guard let source = message.webView, source === Registry.shared.streamView,
                      source.navigationDelegate === self, reloadToken == StreamCoordinator.shared.reloadToken else { return }
            }
            if message.name == "arcveilSettings" {
                guard role == .stream, type == "bxPlayer",
                      message.frameInfo.request.url?.scheme == "https",
                      message.frameInfo.request.url?.host == "play.xbox.com",
                      message.webView?.url?.host == "play.xbox.com" else { return }
                handlePlayerSetting(body)
                return
            }
            let streamOnly = ["streamPlaying", "streamError", "stats", "videoState", "command",
                              "enhance", "clipChunk", "clipEnd", "clipFailed", "pageSignals",
                              "touchInput", "rumble", "rumbleCaps", "autoStart", "autoStartMiss"]
            if streamOnly.contains(type), role != .stream { return }
            if type == "clipChunk" || type == "clipEnd" || type == "clipFailed" {
                guard body["clipID"] as? Int == StreamRecorder.shared.activeClipID else { return }
            }
            if type == "bxPurgeComplete" {
                guard role == .stream, message.frameInfo.isMainFrame,
                      message.webView === Registry.shared.streamView,
                      message.frameInfo.request.url?.scheme == "https",
                      message.frameInfo.request.url?.host == "www.xbox.com",
                      let token = body["token"] as? String,
                      UserDefaults.standard.string(forKey: "betterXCloud.purgeToken") == token else { return }
                UserDefaults.standard.removeObject(forKey: "betterXCloud.purgeToken")
                log.info("betterxcloud", "legacy storage purge acknowledged")
                return
            }
            if type == "gamepadBridgeReady" {
                guard role == .stream, message.frameInfo.isMainFrame,
                      let webView = message.webView,
                      webView === Registry.shared.streamView else { return }
                GamepadBridge.shared.resendSnapshot()
                return
            }
            if type == "bxVisibility" {
                guard role == .stream, message.frameInfo.isMainFrame,
                      message.webView === Registry.shared.streamView,
                      body["bxGeneration"] as? Int == reloadToken,
                      let visible = body["bxVisible"] as? Bool else { return }
                StreamCoordinator.shared.syncEnhancementVisibility(visible)
                return
            }
            if type == "pageSignals", role == .stream, message.frameInfo.isMainFrame,
               let webView = message.webView, webView === Registry.shared.streamView,
               body["bxGeneration"] as? Int == reloadToken {
                if let status = body["bx"] as? String {
                    StreamCoordinator.shared.reportBetterXCloudStatus(status)
                    if status == "startup-failed", StreamCoordinator.shared.phase.isConnecting,
                       webView.url?.host == "www.xbox.com", webView.url?.path.contains("/play/") == true {
                        log.warn("betterxcloud", "legacy bootstrap failed before playback")
                        StreamCoordinator.shared.legacyUnavailable()
                        return
                    }
                }
                if let visible = body["bxVisible"] as? Bool {
                    StreamCoordinator.shared.syncEnhancementVisibility(visible)
                }
            }
            handle(type: type, body: body)
        }

        private func handlePlayerSetting(_ body: [String: Any]) {
            let stream = StreamCoordinator.shared
            guard let session = body["session"] as? Int, stream.acceptsPlayerSettings(session: session),
                  let key = body["key"] as? String else { return }
            let settings = AppSettings.shared
            let pad = GamepadBridge.shared
            if let value = body["value"] as? Bool {
                switch key {
                case "closed": stream.playerSettingsClosed(session: session)
                case "enabled": settings.enhancerEnabled = value
                case "touch": if value != pad.virtualControlsEnabled { pad.toggleVirtualControls() }
                case "rumble": settings.rumbleEnabled = value
                case "left": settings.invertLeftStick = value; pad.inputChanged()
                case "right": settings.invertRightStick = value; pad.inputChanged()
                case "stats": stream.showsStatistics = value
                default: break
                }
            }
            guard let value = body["value"] as? Int else { return }
            switch key {
            case "video.processing.sharpness" where (0...5).contains(value): settings.sharpness = value
            case "video.saturation" where (50...150).contains(value): settings.saturation = value
            case "video.contrast" where (50...150).contains(value): settings.contrast = value
            case "video.brightness" where (50...150).contains(value): settings.brightness = value
            case "intensity" where (50...250).contains(value): settings.rumbleIntensity = Float(value) / 100
            default: break
            }
        }

        private func handle(type: String, body: [String: Any]) {
            switch type {
            case "cloudCatalogue":
                guard role == .cloudCatalogue else { return }
                var seen = Set<String>()
                let rows = body["items"] as? [[String: Any]] ?? []
                let games = rows.compactMap { row -> Game? in
                    guard let id = row["id"] as? String,
                          (8...20).contains(id.count),
                          id.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) }),
                          seen.insert(id.uppercased()).inserted,
                          let slug = row["slug"] as? String, !slug.isEmpty,
                          slug.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-").contains($0) }),
                          let title = row["title"] as? String, !title.isEmpty else { return nil }
                    let poster = (row["image"] as? String).flatMap { URL(string: $0) }
                    let safePoster = poster.flatMap {
                        $0.scheme == "https" && $0.host == "store-images.s-microsoft.com" ? $0 : nil
                    }
                    return Game(id: id, slug: slug, title: title, tagline: "",
                                genre: "Cloud", posterURL: safePoster)
                }
                onCloudCatalogue?(games)
            case "cloudServers":
                // Any page that talks to Xbox can report the servers, not
                // only the player: the list has to be known before a game
                // is started.
                guard role != .signIn else { return }
                let regions = body["regions"] as? [[String: Any]] ?? []
                CloudServers.shared.absorb(regions)
            case "cloudWait":
                guard role != .signIn else { return }
                guard let seconds = body["seconds"] as? Int else { return }
                CloudServers.shared.recordWait(seconds: seconds, for: body["region"] as? String)
                if role == .stream { StreamCoordinator.shared.reportQueueWait(seconds: seconds) }
            case "xboxSearchResults":
                guard role == .searchResults,
                      let href = body["href"] as? String,
                      let sourceURL = URL(string: href),
                      SearchQuery.isSearchPage(sourceURL) else { return }
                let status = body["status"] as? String ?? "error"
                guard ["results", "complete", "empty", "error"].contains(status) else { return }
                let message = body["message"] as? String ?? ""
                var seen = Set<String>()
                let rows = body["items"] as? [[String: Any]] ?? []
                let games = rows.compactMap { row -> Game? in
                    guard let id = row["id"] as? String,
                          (8...20).contains(id.count),
                          id.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) }),
                          seen.insert(id.uppercased()).inserted,
                          let slug = row["slug"] as? String, !slug.isEmpty,
                          slug.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-").contains($0) }),
                          let title = row["title"] as? String, !title.isEmpty else { return nil }
                    let poster = (row["image"] as? String).flatMap { URL(string: $0) }
                    let safePoster: URL? = poster.flatMap {
                        guard $0.scheme == "https" else { return nil }
                        if $0.host == "store-images.s-microsoft.com" { return $0 }
                        return $0.host == "play.xbox.com" && $0.path.hasPrefix("/media/images/") ? $0 : nil
                    }
                    return Game(id: id, slug: slug, title: title, tagline: "",
                                genre: "Cloud", posterURL: safePoster)
                }
                onSearchResults?(sourceURL, games, status, message)
            case "nav":
                let kind = body["kind"] as? String ?? "other"
                StreamCoordinator.shared.pageChanged(kind: kind,
                                                     href: body["href"] as? String ?? "",
                                                     role: role)
            case "streamPlaying":
                let width = body["width"] as? Int ?? 0
                let height = body["height"] as? Int ?? 0
                StreamCoordinator.shared.streamStarted(width: width, height: height)
            case "streamError":
                StreamCoordinator.shared.streamFailed(message: body["message"] as? String ?? "")
            case "autoStart":
                log.info("stream", "pressed the site's \"\(body["label"] as? String ?? "")\" button")
            case "autoStartMiss":
                log.info("stream", "no cloud-play button matched; on the page: "
                        + (body["labels"] as? String ?? "nothing"))
            case "pageSignals":
                let href = body["href"] as? String ?? ""
                let standalone = body["standalone"] as? Bool ?? false
                let displayMode = body["displayMode"] as? Bool ?? false
                let serviceWorker = body["serviceWorker"] as? Bool ?? false
                let touchPoints = body["touchPoints"] as? Int ?? 0
                let platform = body["platform"] as? String ?? ""
                let userAgent = body["userAgent"] as? String ?? ""
                let better = body["bx"] as? String ?? ""
                // The host that will carry the stream, so the connection
                // check measures the machine the game will run on rather
                // than the website's CDN.
                if let region = body["region"] as? String, !region.isEmpty {
                    NetworkCheck.shared.rememberRegion(baseURI: region)
                }
                let buttons = (body["buttons"] as? [String] ?? []).joined(separator: " | ")
                let dialogs = (body["dialogs"] as? [String] ?? []).joined(separator: " | ")
                // The page reports itself every two seconds. Only a change is
                // worth five lines of log.
                let signature = "\(href)|\(standalone)|\(displayMode)|\(serviceWorker)|\(touchPoints)|\(platform)|\(better)|\(buttons)|\(dialogs)"
                guard signature != lastPageSignals else { return }
                lastPageSignals = signature
                log.info("stream", "page signals: standalone=\(standalone) "
                        + "displayMode=\(displayMode) serviceWorker=\(serviceWorker) "
                        + "touch=\(touchPoints) platform=\(platform)")
                log.info("stream", "page path: \(URL(string: href)?.path ?? "")")
                if !userAgent.isEmpty { log.debug("stream", "page sees user agent: \(userAgent)") }
                if !better.isEmpty { log.info("stream", "better xcloud: \(better)") }
                if !buttons.isEmpty { log.info("stream", "buttons: \(buttons)") }
                if !dialogs.isEmpty { log.info("stream", "dialog: \(dialogs)") }
            case "videoState":
                log.debug("stream", "video: \(body["detail"] as? String ?? "")")
            case "stats":
                StreamCoordinator.shared.statsUpdated(StreamStats(payload: body))
            case "command":
                let detail = body["detail"] as? String ?? ""
                log.info("stream", "\(body["command"] as? String ?? "command"): \(detail)")
                StreamCoordinator.shared.show(notice: detail)
            case "enhance":
                let codecs = body["codecs"] as? String ?? ""
                let notes = body["notes"] as? String ?? ""
                StreamCoordinator.shared.enhancementReported(codecs: codecs, notes: notes)
            case "clipChunk":
                StreamRecorder.shared.pageChunk(index: body["index"] as? Int ?? 0,
                                                base64: body["data"] as? String ?? "")
            case "clipEnd":
                guard let count = body["count"] as? Int else {
                    StreamRecorder.shared.pageFailed("Missing final recording chunk count.")
                    return
                }
                StreamRecorder.shared.pageStopped(expectedChunks: count)
            case "clipFailed":
                StreamRecorder.shared.pageFailed(body["message"] as? String ?? "")
            case "touchInput":
                StreamCoordinator.shared.touchInputReported(
                    state: body["state"] as? String ?? "",
                    detail: body["detail"] as? String ?? ""
                )
            case "rumble":
                RumbleBridge.handle(payload: body)
            case "rumbleCaps":
                RumbleBridge.handleCapabilities(payload: body)
            default:
                break
            }
        }

        // MARK: Navigation

        @MainActor
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard role == .stream, webView === Registry.shared.streamView,
                  webView.navigationDelegate === self,
                  reloadToken == StreamCoordinator.shared.reloadToken,
                  StreamCoordinator.shared.usesLegacyBetterXCloud,
                  case .connecting = StreamCoordinator.shared.phase,
                  navigationAction.targetFrame?.isMainFrame == true,
                  let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }
            switch legacyRoute.decide(url) {
            case .allow:
                decisionHandler(.allow)
            case .reset:
                // A policy cancellation can call didFail before the next
                // didStart. Retire the outgoing navigation first.
                activeNavigation = nil
                decisionHandler(.cancel)
                log.info("betterxcloud", "Xbox migrated the legacy launch; trying upstream migration reset once")
                replaceLegacyLoad(in: webView, with: LegacyXboxRoute.resetURL)
            case .unavailable:
                activeNavigation = nil
                decisionHandler(.cancel)
                log.warn("betterxcloud", "legacy site unavailable after migration reset")
                StreamCoordinator.shared.legacyUnavailable()
            }
        }

        @MainActor
        private func replaceLegacyLoad(in view: WKWebView, with url: URL) {
            guard view === Registry.shared.streamView, view.navigationDelegate === self,
                  reloadToken == StreamCoordinator.shared.reloadToken,
                  StreamCoordinator.shared.usesLegacyBetterXCloud,
                  StreamCoordinator.shared.phase.isConnecting else { return }
            activeNavigation = nil
            guard let replacement = view.load(URLRequest(url: url)) else {
                StreamCoordinator.shared.legacyUnavailable()
                return
            }
            activeNavigation = ObjectIdentifier(replacement)
            navigationReloadToken = reloadToken
        }

        @MainActor
        func webView(_ webView: WKWebView,
                     didStartProvisionalNavigation navigation: WKNavigation!) {
            guard let navigation, webView === self.webView, webView.navigationDelegate === self else { return }
            activeNavigation = ObjectIdentifier(navigation)
            navigationReloadToken = reloadToken
            if role == .stream, webView === Registry.shared.streamView {
                StreamCoordinator.shared.loadingChanged(true)
            }
        }

        @MainActor
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let navigation, webView === self.webView, webView.navigationDelegate === self,
                  activeNavigation == ObjectIdentifier(navigation), navigationReloadToken == reloadToken else { return }
            if role == .stream, webView !== Registry.shared.streamView { return }
            if role == .stream, StreamCoordinator.shared.usesLegacyBetterXCloud,
               case .connecting = StreamCoordinator.shared.phase,
               let page = webView.url, let target = loadedURL, target.host == "www.xbox.com" {
                if legacyRoute.consumeLegacyHome(page) {
                    log.info("betterxcloud", "legacy home restored; reopening requested game")
                    replaceLegacyLoad(in: webView, with: target)
                    return
                }
                // Server-side redirects can settle without an action-policy
                // callback. The legacy launch can also land on its store page.
                if legacyRoute.consumeLegacyLaunch(page, target: target) {
                    log.info("betterxcloud", "migration returned directly to the requested game")
                }
                let decision = legacyRoute.settled(page)
                if decision == .reset {
                    log.info("betterxcloud", "legacy launch redirected; attempting migration reset")
                    replaceLegacyLoad(in: webView, with: LegacyXboxRoute.resetURL)
                    return
                }
                if decision == .unavailable {
                    StreamCoordinator.shared.legacyUnavailable()
                    return
                }
            }
            if role == .stream { StreamCoordinator.shared.loadingChanged(false) }
            if role == .signIn, let url = webView.url, XboxSessionPolicy.accountLanding(url) {
                onMicrosoftLanding?()
            }
            if let url = webView.url, url.scheme == "https",
               url.host == "play.xbox.com" || url.host == "www.xbox.com",
               url.path.lowercased().hasSuffix("/auth/msa") {
                if role == .signIn { XboxAuth.shared.signInReturned() }
                else { XboxAuth.shared.noteAuthRedirect() }
            }
        }

        nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!,
                                 withError error: Error) {
            report(error, from: webView, navigation: navigation)
        }

        nonisolated func webView(_ webView: WKWebView,
                                 didFailProvisionalNavigation navigation: WKNavigation!,
                                 withError error: Error) {
            report(error, from: webView, navigation: navigation)
        }

        /// iOS kills a web content process that uses too much memory, and the
        /// view it leaves behind is blank and inert. Without this the player
        /// looked frozen with no reason given.
        @MainActor
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            AppLog.shared.warn("web", "\(role) page process was terminated")
            guard role == .stream else {
                webView.reload()
                return
            }
            guard webView === Registry.shared.streamView, webView.navigationDelegate === self else { return }
            StreamCoordinator.shared.streamFailed(
                message: "The player process was shut down by iOS."
            )
        }

        // MARK: Popups
        //
        // Microsoft's sign-in can open a new window. A webview with no
        // WKUIDelegate silently discards that request, so the button appears
        // to do nothing. Returning nil and loading the request in the current
        // webview keeps the flow in one place, where the shared data store and
        // the session both already live.
        @MainActor
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            guard let url = navigationAction.request.url,
                  navigationAction.targetFrame == nil else { return nil }
            AppLog.shared.debug("web", "following popup to \(url.host ?? "a new window")")

            if role == .signIn {
                // Keep Microsoft sign-in popups as their own top-level WebView.
                // Redirecting target=_blank into the current page can discard
                // the popup's user-activation/WebAuthn context used by passkeys.
                // WebKit supplies the popup configuration, which retains the
                // shared persistent Xbox website data store; set it explicitly
                // so a passkey sign-in in the popup lands in the same session
                // the rest of the app reads.
                configuration.websiteDataStore = .default()
                let popup = WKWebView(frame: webView.bounds, configuration: configuration)
                // Preserve the opener's user agent: advertising a different,
                // obsolete browser to the credential popup can change the
                // provider's WebAuthn capabilities mid-flow.
                popup.customUserAgent = webView.customUserAgent
                popup.navigationDelegate = self
                popup.uiDelegate = self
                popup.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                webView.addSubview(popup)
                signInPopups.append(popup)
                return popup
            }

            webView.load(navigationAction.request)
            return nil
        }

        @MainActor
        func webViewDidClose(_ webView: WKWebView) {
            guard let index = signInPopups.firstIndex(where: { $0 === webView }) else { return }
            webView.stopLoading()
            webView.navigationDelegate = nil
            webView.uiDelegate = nil
            webView.removeFromSuperview()
            signInPopups.remove(at: index)
        }

        // The site uses these for consent and error prompts; without a
        // delegate they never appear and the page waits forever.
        @MainActor
        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo) async {
            AppLog.shared.info("web", "page alert: \(message)")
        }

        @MainActor
        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo) async -> Bool {
            AppLog.shared.info("web", "page confirm: \(message)")
            return true
        }

        private nonisolated func report(_ error: Error, from source: WKWebView, navigation: WKNavigation?) {
            let navigationID = navigation.map { ObjectIdentifier($0) }
            let domain = (error as NSError).domain
            let code = (error as NSError).code
            let detail = error.localizedDescription
            Task { @MainActor in
                // -999 is "a newer navigation replaced this one", which is
                // normal on a single-page app and must not look like a failure.
                guard code != NSURLErrorCancelled, source === self.webView,
                      source.navigationDelegate === self else { return }
                if let navigationID {
                    guard self.activeNavigation == navigationID,
                          self.navigationReloadToken == self.reloadToken else { return }
                }
                if role == .stream {
                    let stream = StreamCoordinator.shared
                    guard source === Registry.shared.streamView,
                          self.reloadToken == stream.reloadToken else { return }
                    if stream.usesLegacyBetterXCloud {
                        switch self.legacyRoute.failure(domain: domain, code: code, hasNavigation: navigationID != nil) {
                        case .ignore:
                            return
                        case .standard where stream.phase.isConnecting:
                            AppLog.shared.warn("betterxcloud", "Legacy navigation interrupted (\(domain) \(code)). Retrying on the current site.")
                            stream.legacyUnavailable()
                            return
                        case .standard, .report:
                            break
                        }
                    }
                }
                AppLog.shared.warn("web", "\(role) navigation failed: \(detail)")
                if role == .stream {
                    StreamCoordinator.shared.loadingChanged(false)
                    StreamCoordinator.shared.streamFailed(message: detail)
                } else if role == .searchResults, let loadedURL {
                    onSearchResults?(loadedURL, [], "error",
                                    "Xbox's search page could not be loaded. Check your connection and try again.")
                }
            }
        }
    }
}
