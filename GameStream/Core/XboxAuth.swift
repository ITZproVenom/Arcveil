import Foundation
import Combine
import UIKit
import WebKit

/// Verifies account and cloud catalogue access. The service can also
/// require separate authorization once it allocates a cloud console.
///
/// The rule this class exists to enforce: GameStream never decides it is
/// signed in on its own. It asks the Xbox page whether a valid cloud-gaming
/// token exists. Guessing from cookie names is what made 1.x report a
/// successful sign-in and then drop the user on a sign-in page when they
/// pressed Play.
@MainActor
final class XboxAuth: NSObject, ObservableObject {
    static let shared = XboxAuth()

    /// Deliberately has no "checking" case.
    ///
    /// A re-check is not a different kind of session, and the root view picks
    /// its screen from this value. When checking was a state, every poll while
    /// the sign-in sheet was open swapped the screen out and back, which tore
    /// down the view owning the sheet and made it close and reopen on a loop.
    enum State: Equatable {
        case unknown
        case signedOut
        case signedIn(gamertag: String)

        var isSignedIn: Bool {
            if case .signedIn = self { return true }
            return false
        }

        var gamertag: String? {
            if case .signedIn(let tag) = self, !tag.isEmpty { return tag }
            return nil
        }
    }

    @Published private(set) var state: State = .unknown
    /// Progress, shown as an indicator. It never changes which screen is up.
    @Published private(set) var isChecking = false
    /// Where the token was found, shown in Diagnostics so a failed sign-in can
    /// be explained instead of guessed at.
    @Published private(set) var tokenSource: String = ""
    @Published private(set) var tokenExpires: String = ""
    @Published private(set) var lastCheck: Date?
    @Published private(set) var lastError: String?

    static let playURL = URL(string: "https://play.xbox.com/")!

    // The sign-in sheet owns its view. Keep a weak reference only while it
    // is presented. A separate view is used only to restore a saved login.
    private weak var loginView: WKWebView?
    var loginWindow: UIWindow? { loginView?.window }
    private var loginDocumentReady = false
    /// A rejected exchange needs a user retry or fresh navigation. Poll only
    /// while waiting for the account, never POST a rejected grant every 2s.
    private var needsManualCheck = false

    /// Matches mobile Safari, because Xbox's edge rejects the stock WebView
    /// user agent and serves an access-denied page instead of the site.
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) "
        + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1"

    // Block session provisioning at the network layer, including requests
    // made by a single-page app without a top-level navigation.
    private static var rules: WKContentRuleList?
    static func loginRules() async -> WKContentRuleList? {
        if let rules { return rules }
        let source = #"[{"trigger":{"url-filter":".*[.]gssv-play-prod[.]xboxlive[.]com/v[0-9]+/sessions/.*"},"action":{"type":"block"}}]"#
        let result: WKContentRuleList? = await withCheckedContinuation { continuation in
            WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "ArcveilLoginOnly1",
                                                                    encodedContentRuleList: source) { list, _ in
                continuation.resume(returning: list)
            }
        }
        if result == nil { shared.lastError = "Couldn’t prepare the Xbox login window. Try signing in again." }
        rules = result
        return result
    }

    private var probeView: WKWebView?
    private var probeLoaded = false
    private var probeLoading = false
    /// The navigation whose completion is allowed to release probe waiters.
    private var probeNavigationID: ObjectIdentifier?
    /// Which load the timeout belongs to, so a timer armed for one attempt
    /// cannot abandon the next one.
    private var probeLoadGeneration = 0
    /// Every caller waiting on the current load. A single continuation slot
    /// would be overwritten when two checks overlap, and the overwritten one
    /// would never resume, hanging the app on "Checking your Xbox session".
    private var probeWaiters: [CheckedContinuation<Void, Never>] = []
    /// The in-flight check, so overlapping callers share one result instead of
    /// racing each other through the same webview.
    private var refreshTask: Task<State, Never>?
    /// Invalidates work that finishes after a user signs out.
    private var authGeneration = 0
    /// A rejected cached result must not dismiss the repair sheet immediately.
    @Published private(set) var renewalRequired = false
    private var signingOut = false
    private var watchTask: Task<Void, Never>?
    private let log = AppLog.shared

    func requireRenewal() {
        guard !signingOut else { return }
        renewalRequired = true
        webLogin = nil
        cancelWebCheck()
    }

    private func cancelWebCheck() {
        authGeneration &+= 1
        refreshTask?.cancel()
        refreshTask = nil
        isChecking = false
        lastError = nil
        needsManualCheck = false
        closeProbe()
    }

    // Always invalidate a pending restore before using the account in front
    // of the user. Navigation can also replace the document in the same view.
    func attachLoginView(_ view: WKWebView) {
        guard !usesSystemSignIn, !signingOut else { return }
        cancelWebCheck()
        loginView = view
        loginDocumentReady = false
    }

    func loginNavigationStarted(_ view: WKWebView) {
        guard view === loginView else { return }
        loginDocumentReady = false
        cancelWebCheck()
    }

    func loginDocumentLoaded(_ view: WKWebView) {
        guard view === loginView, XboxSessionPolicy.isPlayOrigin(view.url) else { return }
        loginDocumentReady = true
        Task { [weak self, weak view] in
            guard let self, let view, self.loginView === view, self.watchTask != nil else { return }
            await self.refresh(reason: "Xbox sign-in page ready")
        }
    }

    func detachLoginView(_ view: WKWebView) {
        guard loginView === view else { return }
        loginView = nil
        loginDocumentReady = false
        if refreshTask != nil { cancelWebCheck() }
    }

    @Published private(set) var usesSystemSignIn = false
    private var nativeSignInRunning = false
    private static let modeKey = "arcveil.experimental.nativeStreaming"

    private override init() {
        super.init()
        usesSystemSignIn = NativeXboxAuth.shared.isConfigured
            && (UserDefaults.standard.object(forKey: Self.modeKey) as? Bool ?? true)
    }

    // A login method never selects a player. Only the sign-in code may
    // open WebKit. Catalog, queue status and gameplay use this same API.
    private var webLogin: NativeLogin?
    @Published private(set) var privateSession = false
    private var skipSavedLogin = false

    func streamingLogin(force: Bool = false) async throws -> NativeLogin {
        guard !signingOut, state.isSignedIn, !renewalRequired else { throw NativeAuthError.signInRequired }
        if usesSystemSignIn { return try await NativeXboxAuth.shared.refresh(force: force) }
        guard !force, let webLogin, webLogin.expires.timeIntervalSinceNow > 30 else {
            throw NativeAuthError.signInRequired
        }
        return webLogin
    }

    func transferToken() async throws -> String {
        let microsoft = NativeXboxAuth.shared
        return try await ConsoleAuthorizationError.grant(configured: microsoft.isConfigured,
                                                         systemSignIn: usesSystemSignIn) {
            try await microsoft.transferToken()
        }
    }

    private func closeProbe() {
        probeView?.stopLoading()
        probeView?.navigationDelegate = nil
        probeView?.removeFromSuperview()
        probeView = nil
        finishProbeLoad(success: false, detail: "login finished")
        probeLoaded = false
    }

    /// Read and exchange in one evaluation on the same verified document.
    /// Never send the account grant through the page world or a script handler.
    private func verifyLogin(in view: WKWebView) async throws -> NativeLogin? {
        guard XboxSessionPolicy.isPlayOrigin(view.url) else { return nil }
        let text = try await WebScripts.loginReport(in: view, body: WebScripts.loginBody)
        return try NativeAuthProtocol.webLogin(from: text)
    }

    func chooseSystemSignIn(_ enabled: Bool) async {
        guard !StreamCoordinator.shared.phase.isActive, !nativeSignInRunning, !signingOut,
              !enabled || NativeXboxAuth.shared.isConfigured, enabled != usesSystemSignIn else { return }
        NativeXboxAuth.shared.reset()
        switchLoginSource(enabled)
        apply(.unknown)
        await refresh(reason: "login method changed")
    }

    private func switchLoginSource(_ enabled: Bool) {
        webLogin = nil
        needsManualCheck = false
        authGeneration &+= 1
        refreshTask?.cancel()
        refreshTask = nil
        endWatching()
        loginView = nil
        closeProbe()
        NativeGameCards.shared.reset()
        CloudCatalogue.shared.reset()
        CloudServers.shared.reset()
        NetworkCheck.shared.resetRegion()
        lastCheck = nil
        renewalRequired = false
        tokenSource = ""
        tokenExpires = ""
        lastError = nil
        isChecking = false
        privateSession = false
        skipSavedLogin = false
        usesSystemSignIn = enabled
        UserDefaults.standard.set(enabled, forKey: Self.modeKey)
    }

    private func accept(_ login: NativeLogin) {
        lastCheck = Date()
        lastError = nil
        tokenExpires = ISO8601DateFormatter().string(from: login.expires)
        tokenSource = privateSession ? "Xbox cloud · Private pairing" :
            usesSystemSignIn ? "Xbox cloud · Microsoft" : "Xbox cloud · Web sign-in"
        renewalRequired = false
        let entries: [[String: Any]] = login.regions.map {
            ["name": $0.name, "baseUri": $0.baseURL.absoluteString, "isDefault": $0.isDefault]
        }
        CloudServers.shared.absorb(entries)
        apply(.signedIn(gamertag: login.gamertag))
    }

    func nativeSignIn(forConsole session: NativeStreamSession? = nil,
                      showCode: ((NativeAuthProtocol.DevicePrompt) -> Void)? = nil) async {
        guard !isChecking, !nativeSignInRunning, !signingOut else { return }
        if let session {
            guard !usesSystemSignIn, NativeXboxAuth.shared.isConfigured,
                  StreamCoordinator.shared.nativeSession === session,
                  session.consoleIssue == .systemSignInRequired else { return }
        } else if !usesSystemSignIn { return }
        nativeSignInRunning = true
        isChecking = true
        lastError = nil
        defer { isChecking = false; nativeSignInRunning = false }
        let generation = authGeneration
        do {
            let login = try await NativeXboxAuth.shared.signIn(showCode: showCode)
            guard generation == authGeneration, !Task.isCancelled else { return }
            if let session {
                // Keep the saved Xbox login and selected game on cancellation.
                // Never attach a different account to the original reservation.
                guard StreamCoordinator.shared.nativeSession === session,
                      session.consoleIssue == .systemSignInRequired else { return }
                switchLoginSource(true)
            }
            accept(login)
            StreamCoordinator.shared.resumeAfterSignIn(forConsole: session)
        } catch {
            if generation == authGeneration && !Task.isCancelled {
                lastError = (error as? NativeAuthError)?.errorDescription ?? "Sign-in cancelled."
            }
        }
    }

    func nativeCatalog() async {
        let generation = authGeneration
        guard state.isSignedIn, !StreamCoordinator.shared.phase.isActive else { return }
        do {
            let login = try await streamingLogin()
            let region = try login.region(named: NativePreferences.shared.config.region)
            let titles = try await XboxStreamingAPI.native(login, region).titles()
            guard generation == authGeneration, !Task.isCancelled else { return }
            NativeGameCards.shared.replace(titles, for: region.name)
            CloudCatalogue.shared.absorb(titles.map { Game(id: $0.productID, title: $0.name) })
        } catch {
            if generation == authGeneration && !Task.isCancelled {
                log.warn("catalog", "Cloud titles unavailable. Keeping local catalog.")
            }
        }
    }

    // MARK: - Shared configuration

    /// Only the Microsoft/Xbox sign-in sheet and its login check share storage.
    static func makeConfiguration(isPrivate: Bool = false) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = isPrivate ? .nonPersistent() : .default()
        configuration.allowsInlineMediaPlayback = false
        configuration.allowsPictureInPictureMediaPlayback = false
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        // Microsoft's sign-in may open its own window; the UI delegate keeps
        // that navigation in the same webview rather than losing it.
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true

        let pagePreferences = WKWebpagePreferences()
        pagePreferences.allowsContentJavaScript = true
        configuration.defaultWebpagePreferences = pagePreferences
        return configuration
    }

    // MARK: - Checking

    /// Share one in-flight check for the current sign-in document.
    ///
    /// Calls made while a check is running join that check. Launch, the scene
    /// becoming active and the sign-in watcher all fire at once, and letting
    /// them each drive the probe independently is what makes the shared
    /// continuation slot collide.
    @discardableResult
    func refresh(reason: String) async -> State {
        guard !nativeSignInRunning, !signingOut else { return state }
        if loginView != nil && needsManualCheck {
            guard reason == "manual check" || reason == "pairing returned" else { return state }
            needsManualCheck = false
            lastError = nil
        }
        if let existing = refreshTask {
            log.debug("auth", "joining the check already running (\(reason))")
            return await existing.value
        }
        let generation = authGeneration
        let task = Task { [weak self] () -> State in
            guard let self else { return .unknown }
            return await self.performRefresh(reason: reason, generation: generation)
        }
        refreshTask = task
        let result = await task.value
        if generation == authGeneration { refreshTask = nil }
        return result
    }

    private func performRefresh(reason: String, generation: Int) async -> State {
        guard generation == authGeneration, !Task.isCancelled else { return state }
        isChecking = true
        defer { if generation == authGeneration { isChecking = false } }
        log.debug("auth", "checking (\(reason))")

        if usesSystemSignIn {
            do {
                let login = try await NativeXboxAuth.shared.refresh()
                guard generation == authGeneration else { return state }
                accept(login)
            } catch {
                guard generation == authGeneration else { return state }
                let issue = error as? NativeAuthError
                lastError = issue == .signInRequired ? nil : issue?.errorDescription
                if !state.isSignedIn || issue == .signInRequired { apply(.signedOut) }
            }
            return state
        }

        if !renewalRequired, let webLogin, webLogin.expires.timeIntervalSinceNow > 90 {
            return state
        }
        // No background account check can instantiate a web view during play.
        guard !StreamCoordinator.shared.phase.isActive || (renewalRequired && watchTask != nil) else { return state }
        defer { if generation == authGeneration { closeProbe() } }

        if let view = loginView {
            // Microsoft redirects and the pairing page can be in flight for
            // several seconds. Wait for Xbox to commit before inspecting it.
            guard loginDocumentReady, watchTask != nil, XboxSessionPolicy.isPlayOrigin(view.url) else {
                return state
            }
            return await checkDocument(view, visible: true, generation: generation, reason: reason)
        }
        // A temporary login must never silently turn into the saved account
        // after an expiry, foreground transition or explicit private sign-out.
        guard watchTask == nil, !skipSavedLogin else { return state }
        await ensureProbeLoaded()
        guard generation == authGeneration, !Task.isCancelled, loginView == nil else { return state }
        guard probeLoaded, let view = probeView, XboxSessionPolicy.isPlayOrigin(view.url) else {
            if !state.isSignedIn { apply(.signedOut) }
            return state
        }
        return await checkDocument(view, visible: false, generation: generation, reason: reason)
    }

    private func checkDocument(_ view: WKWebView, visible: Bool, generation: Int, reason: String) async -> State {
        func isCurrent() -> Bool {
            guard authGeneration == generation, !Task.isCancelled, XboxSessionPolicy.isPlayOrigin(view.url) else {
                return false
            }
            if visible { return loginView === view && loginDocumentReady && watchTask != nil }
            return watchTask == nil && !skipSavedLogin && loginView == nil && probeView === view && probeLoaded
        }
        // Poll the visible page once per turn of the watcher. Never occupy
        // the Check button through a second page load or a long retry loop.
        let attempts = visible ? 1 : 4
        for attempt in 0..<attempts {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(650)) }
            guard isCurrent() else { return state }
            do {
                let login = try await verifyLogin(in: view)
                guard isCurrent() else { return state }
                lastCheck = Date()
                guard let login else {
                    // Keep watching for a delayed account update. Give a manual
                    // check an explicit result even when the site shows an avatar.
                    if visible && reason == "manual check" {
                        lastError = "Xbox hasn’t confirmed cloud access yet. If you already signed in, try Xbox code or passkey."
                    }
                    continue
                }
                privateSession = !view.configuration.websiteDataStore.isPersistent
                skipSavedLogin = privateSession
                webLogin = login
                closeProbe()
                accept(login)
                return state
            } catch {
                guard isCurrent() else { return state }
                lastCheck = Date()
                if let issue = error as? NativeAuthError {
                    lastError = issue.errorDescription
                    needsManualCheck = visible && issue != .storage
                } else if !visible || reason == "manual check" {
                    lastError = "Couldn’t check this Xbox page. Reload it and try again."
                }
                if !visible && !state.isSignedIn { apply(.signedOut) }
                return state
            }
        }
        if !visible && !StreamCoordinator.shared.phase.isActive {
            webLogin = nil
            apply(.signedOut)
        }
        return state
    }

    /// Poll while a sign-in sheet is open so the app can dismiss it the moment
    /// the token appears, rather than asking the user to guess when to close it.
    func beginWatching() {
        guard watchTask == nil else { return }
        log.debug("auth", "watching for sign-in")
        watchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self, !Task.isCancelled else { return }
                let state = await self.refresh(reason: "watch")
                if state.isSignedIn && !self.renewalRequired { return }
            }
        }
    }

    func endWatching() {
        watchTask?.cancel()
        watchTask = nil
        if !isChecking { closeProbe() }
    }

    // MARK: - Signing out

    func signOut() async {
        guard !signingOut else { return }
        signingOut = true
        renewalRequired = false
        isChecking = true
        defer { signingOut = false; isChecking = false }
        log.info("auth", "signing out")
        NativeGameCards.shared.reset()
        CloudCatalogue.shared.reset()
        // The servers belong to the account that is leaving.
        CloudServers.shared.reset()
        NetworkCheck.shared.resetRegion()
        webLogin = nil
        needsManualCheck = false
        authGeneration &+= 1
        refreshTask?.cancel()
        refreshTask = nil
        endWatching()
        loginView = nil
        apply(.unknown)
        closeProbe()
        tokenSource = ""
        tokenExpires = ""

        if privateSession {
            privateSession = false
            lastError = nil
            apply(.signedOut)
            return
        }
        if usesSystemSignIn {
            do {
                try NativeXboxAuth.shared.signOut()
                lastError = nil
            } catch { lastError = "Could not clear the saved account. Unlock the device and retry." }
            apply(.signedOut)
            return
        }
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes: types)
        let matching = records.filter { record in
            let name = record.displayName.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            let domains = ["xbox.com", "xboxlive.com", "live.com", "microsoft.com",
                           "microsoftonline.com", "msauth.net", "msauthimages.net",
                           "msftauth.net", "msftauthimages.net"]
            return domains.contains { name == $0 || name.hasSuffix("." + $0) }
        }
        await store.removeData(ofTypes: types, for: matching)

        // The next check reloads the probe through the same state machine.
        // Loading it here raced that machine, and a reply arriving outside it
        // was discarded, leaving the probe marked unloaded either way.
        probeLoaded = false
        lastError = nil
        apply(.signedOut)
        log.info("auth", "cleared \(matching.count) website data record(s)")
    }

    /// Publishes only genuine changes, so a repeated check does not churn the
    /// view tree for no reason.
    private func apply(_ next: State) {
        guard state != next else { return }
        state = next
    }

    // MARK: - Probe webview

    private func ensureProbeLoaded() async {
        if probeView == nil {
            let generation = authGeneration
            guard let rules = await Self.loginRules(), generation == authGeneration, !Task.isCancelled else { return }
            let configuration = Self.makeConfiguration()
            configuration.userContentController.add(rules)
            let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1),
                                 configuration: configuration)
            view.customUserAgent = Self.userAgent
            view.navigationDelegate = self
            view.isHidden = true
            view.isUserInteractionEnabled = false
            // A webview attached to a window loads reliably; a fully detached
            // one can be throttled by the system and never finish.
            attachToWindow(view)
            probeView = view
        } else if probeView?.superview == nil, let view = probeView {
            // The first attempt can happen before any window exists, and a
            // fully detached webview is throttled by the system and may never
            // finish loading.
            attachToWindow(view)
        }

        guard !probeLoaded, let probeView else { return }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            probeWaiters.append(continuation)
            guard !probeLoading else { return }
            probeLoading = true
            probeLoadGeneration += 1
            let generation = probeLoadGeneration
            let request = URLRequest(url: Self.playURL, cachePolicy: .reloadIgnoringLocalCacheData)
            let navigation = probeView.load(request)
            probeNavigationID = navigation.map { ObjectIdentifier($0) }
            guard navigation != nil else {
                finishProbeLoad(success: false, detail: "navigation did not start",
                                 generation: generation)
                return
            }
            // Never let a hung network request block the UI forever.
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(12))
                guard let self, self.probeLoading,
                      self.probeLoadGeneration == generation else { return }
                self.log.warn("auth", "probe load timed out")
                self.finishProbeLoad(success: false, detail: "timed out",
                                     generation: generation)
            }
        }
    }

    private func attachToWindow(_ view: WKWebView) {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard let window = scene?.windows.first else { return }
        window.addSubview(view)
        window.sendSubviewToBack(view)
    }

    private func finishProbeLoad(success: Bool, detail: String,
                                 navigation: WKNavigation? = nil, generation: Int? = nil) {
        guard probeLoading else { return }
        if let generation, generation != probeLoadGeneration { return }
        if let navigation,
           probeNavigationID != ObjectIdentifier(navigation) { return }
        probeLoading = false
        probeLoaded = success
        probeNavigationID = nil
        if !success { log.warn("auth", "probe load failed: \(detail)") }
        let waiters = probeWaiters
        probeWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }
}

extension XboxAuth: WKNavigationDelegate {
    @MainActor
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === probeView else { return }
        finishProbeLoad(success: false, detail: "authentication process terminated")
        probeLoaded = false
        probeView?.navigationDelegate = nil
        probeView?.removeFromSuperview()
        probeView = nil
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let navigation else { return }
        Task { @MainActor in
            finishProbeLoad(success: true, detail: "", navigation: navigation)
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!,
                             withError error: Error) {
        guard let navigation else { return }
        let detail = error.localizedDescription
        Task { @MainActor in
            finishProbeLoad(success: false, detail: detail, navigation: navigation)
        }
    }

    nonisolated func webView(_ webView: WKWebView,
                             didFailProvisionalNavigation navigation: WKNavigation!,
                             withError error: Error) {
        guard let navigation else { return }
        let detail = error.localizedDescription
        Task { @MainActor in
            finishProbeLoad(success: false, detail: detail, navigation: navigation)
        }
    }
}
