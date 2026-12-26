import Foundation
import Combine
import UIKit
import WebKit

/// Knows whether the user can actually stream, and nothing else.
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

    /// A document on the play.xbox.com origin is required to read the site's
    /// localStorage. robots.txt is a real same-origin document and costs a
    /// fraction of what loading the full single-page app would, but a
    /// `text/plain` document is not guaranteed to expose storage, so the full
    /// page is kept as a fallback rather than assumed unnecessary.
    private static let probeCandidates: [URL] = [
        URL(string: "https://play.xbox.com/robots.txt")!,
        URL(string: "https://play.xbox.com/play")!
    ]
    static let playURL = URL(string: "https://play.xbox.com/play")!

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
    private var probeIndex = 0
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
    private var rejectedExpiry = ""
    private var loginReturned = false
    private var signingOut = false

    func requireRenewal() {
        guard !signingOut else { return }
        renewalRequired = true
        rejectedExpiry = accountExpiry
        loginReturned = false
        lastRedirectNote = nil
        webLogin = nil
        accountExpiry = ""
        authGeneration &+= 1
        refreshTask?.cancel()
        refreshTask = nil
        isChecking = false
        probeView?.stopLoading()
        finishProbeLoad(success: false, detail: "retry with Xbox")
        probeLoaded = false
        probeIndex = 1
    }

    /// Only an Xbox callback in the dedicated login view can signal a return.
    /// A positive Xbox cloud-session check is still required afterwards.
    func signInReturned() {
        loginReturned = true
        noteAuthRedirect()
    }
    private var watchTask: Task<Void, Never>?
    private var lastRedirectNote: Date?
    private let log = AppLog.shared

    private var probeURL: URL {
        Self.probeCandidates[min(probeIndex, Self.probeCandidates.count - 1)]
    }

    @Published private(set) var usesSystemSignIn = false
    private var nativeSignInRunning = false
    private static let modeKey = "arcveil.experimental.nativeStreaming"

    private override init() {
        super.init()
        usesSystemSignIn = NativeXboxAuth.shared.isConfigured && UserDefaults.standard.bool(forKey: Self.modeKey)
    }

    // A login method never selects a player. Only the sign-in code may
    // open WebKit. Catalog, queue status and gameplay use this same API.
    private var webLogin: NativeLogin?
    private var accountExpiry = ""

    func streamingLogin(force: Bool = false) async throws -> NativeLogin {
        guard !signingOut, state.isSignedIn, !renewalRequired else { throw NativeAuthError.signInRequired }
        if usesSystemSignIn { return try await NativeXboxAuth.shared.refresh(force: force) }
        guard !force, let webLogin, webLogin.expires.timeIntervalSinceNow > 30 else {
            throw NativeAuthError.signInRequired
        }
        return webLogin
    }

    func transferToken() async throws -> String {
        // A streaming login cannot be substituted for separate transfer permission.
        guard usesSystemSignIn else { throw NativeAuthError.transfer }
        return try await NativeXboxAuth.shared.transferToken()
    }

    private func closeProbe() {
        probeView?.stopLoading()
        probeView?.navigationDelegate = nil
        probeView?.removeFromSuperview()
        probeView = nil
        finishProbeLoad(success: false, detail: "login finished")
        probeLoaded = false
        probeIndex = 0
    }

    private func loginResult(_ view: WKWebView, finish: Bool = false) async throws -> Any? {
        guard view === probeView, let url = view.url, url.scheme == "https", url.host == "play.xbox.com",
              url.port == nil || url.port == 443 else { throw NativeAuthError.xbox }
        let script = (finish ? WebScripts.finishLoginJS + "\n" : "") + "return " + WebScripts.authProbeJS
        return try await view.callAsyncJavaScript(script, arguments: [:], in: nil, in: .defaultClient)
    }

    private func finishWebLogin(_ view: WKWebView) async throws -> NativeLogin {
        guard let result = try await loginResult(view, finish: true) as? String else { throw NativeAuthError.response }
        switch result {
        case "denied": throw NativeAuthError.offering
        case "expired": throw NativeAuthError.signInRequired
        case "unavailable": throw NativeAuthError.network
        default:
            guard let tag = authPayload(from: result)?["gamertag"] as? String else { throw NativeAuthError.response }
            return try NativeAuthProtocol.cloudLogin(from: Data(result.utf8), gamertag: tag)
        }
    }

    func chooseSystemSignIn(_ enabled: Bool) async {
        guard !StreamCoordinator.shared.phase.isActive, !nativeSignInRunning, !signingOut,
              !enabled || NativeXboxAuth.shared.isConfigured, enabled != usesSystemSignIn else { return }
        webLogin = nil
        accountExpiry = ""
        authGeneration &+= 1
        refreshTask?.cancel()
        refreshTask = nil
        endWatching()
        probeView?.stopLoading()
        probeView?.navigationDelegate = nil
        probeView?.removeFromSuperview()
        probeView = nil
        finishProbeLoad(success: false, detail: "login method changed")
        probeLoaded = false
        NativeXboxAuth.shared.reset()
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
        apply(.unknown)
        usesSystemSignIn = enabled
        UserDefaults.standard.set(enabled, forKey: Self.modeKey)
        await refresh(reason: "login method changed")
    }

    private func accept(_ login: NativeLogin) {
        lastCheck = Date()
        lastError = nil
        tokenExpires = ISO8601DateFormatter().string(from: login.expires)
        tokenSource = "Native Xbox cloud"
        renewalRequired = false
        let entries: [[String: Any]] = login.regions.map {
            ["name": $0.name, "baseUri": $0.baseURL.absoluteString, "isDefault": $0.isDefault]
        }
        CloudServers.shared.absorb(entries)
        apply(.signedIn(gamertag: login.gamertag))
    }

    func nativeSignIn() async {
        guard usesSystemSignIn, !isChecking, !nativeSignInRunning else { return }
        nativeSignInRunning = true
        isChecking = true
        lastError = nil
        defer { isChecking = false; nativeSignInRunning = false }
        let generation = authGeneration
        do {
            let login = try await NativeXboxAuth.shared.signIn()
            guard generation == authGeneration else { return }
            accept(login)
            StreamCoordinator.shared.resumeAfterSignIn()
        } catch {
            if generation == authGeneration {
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
    static func makeConfiguration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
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

    /// Re-read the token. Safe to call often; it reuses one hidden webview.
    ///
    /// Calls made while a check is running join that check. Launch, the scene
    /// becoming active and the sign-in watcher all fire at once, and letting
    /// them each drive the probe independently is what makes the shared
    /// continuation slot collide.
    @discardableResult
    func refresh(reason: String) async -> State {
        guard !nativeSignInRunning, !signingOut else { return state }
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
        defer { if generation == authGeneration && watchTask == nil { closeProbe() } }

        // A loaded Play document can be days old. Let the official site use
        // its persistent sign-in state before deciding the session is gone.
        if (reason == "foreground" || reason == "before play") && lastCheck != nil &&
            XboxSessionPolicy.checkBeforePlay(lastCheck: lastCheck, expires: tokenExpires) {
            probeIndex = 1
            probeLoaded = false
        }
        await ensureProbeLoaded()
        guard generation == authGeneration, !Task.isCancelled else { return state }
        // A document that never loaded cannot be asked anything, so move to
        // the next probe URL before giving up on the session.
        if !probeLoaded, advanceProbeCandidate() {
            await ensureProbeLoaded()
        }

        guard generation == authGeneration, !Task.isCancelled else { return state }
        guard probeLoaded, let probeView else {
            lastError = "Could not load the Xbox sign-in page. Check your connection."
            lastCheck = Date()
            applyUndetermined()
            return state
        }

        var result: Any?
        var probeError: String?
        do {
            result = try await loginResult(probeView)
        } catch {
            // The lightweight robots.txt document can load successfully yet
            // still reject JavaScript evaluation. That is not proof that the
            // Xbox account is signed out; try the full Xbox page before
            // changing the app's account state.
            probeError = "Xbox login could not be checked."
        }

        guard generation == authGeneration, !Task.isCancelled else { return state }
        let initialPayload = authPayload(from: result)
        let needsFullPageProbe = probeIndex == 0 && (
            probeError != nil
                || initialPayload == nil
                || initialPayload?["signedIn"] as? Bool != true
                || (XboxSessionPolicy.expiry(initialPayload?["expires"] as? String ?? "")?.timeIntervalSinceNow ?? 3600) < 180
        )
        if needsFullPageProbe, advanceProbeCandidate() {
            await ensureProbeLoaded()
            guard generation == authGeneration, !Task.isCancelled else { return state }
            guard probeLoaded, self.probeView === probeView else {
                lastError = "Could not load the full Xbox sign-in page."
                lastCheck = Date()
                applyUndetermined()
                return state
            }
            do {
                result = try await loginResult(probeView)
            } catch {
                guard generation == authGeneration, !Task.isCancelled else { return state }
                lastError = "Xbox login could not be checked."
                lastCheck = Date()
                applyUndetermined()
                return state
            }
        } else if let probeError {
            probeLoaded = false
            lastError = probeError
            log.error("auth", "probe failed: \(probeError)")
            lastCheck = Date()
            applyUndetermined()
            return state
        }

        guard generation == authGeneration, !Task.isCancelled else { return state }
        guard var payload = authPayload(from: result) else {
            return inconclusiveCheck()
        }

        // Only a successful read of Xbox storage can establish signed-out
        // state. A failed retry must not reuse a prior empty response.
        func usable(_ data: [String: Any]) -> Bool {
            guard data["signedIn"] as? Bool == true else { return false }
            if !renewalRequired || loginReturned { return true }
            guard let expiry = XboxSessionPolicy.expiry(data["expires"] as? String ?? "") else { return false }
            return expiry != XboxSessionPolicy.expiry(rejectedExpiry)
        }
        if !usable(payload) {
            let tries = reason == "launch" || reason == "recover player" ? 6 : 2
            let wait = reason == "launch" ? 1.5 : 0.8
            for _ in 0..<tries {
                try? await Task.sleep(for: .seconds(wait))
                guard generation == authGeneration, !Task.isCancelled else { return state }
                let again = try? await loginResult(probeView)
                guard generation == authGeneration, !Task.isCancelled else { return state }
                guard let next = authPayload(from: again) else { return inconclusiveCheck() }
                payload = next
                if usable(next) { break }
            }
        }
        guard probeLoaded, probeView === self.probeView,
              probeView.url?.scheme == "https", probeView.url?.host == "play.xbox.com",
              payload["signedIn"] is Bool,
              (payload["error"] as? String)?.isEmpty == true else {
            return inconclusiveCheck()
        }
        lastCheck = Date()
        guard usable(payload) else {
            if !StreamCoordinator.shared.phase.isActive {
                webLogin = nil
                apply(.signedOut)
            }
            return state
        }
        do {
            let login = try await finishWebLogin(probeView)
            guard generation == authGeneration, self.probeView === probeView, !Task.isCancelled else { return state }
            accountExpiry = payload["expires"] as? String ?? ""
            rejectedExpiry = ""
            loginReturned = false
            webLogin = login
            closeProbe()
            accept(login)
        } catch {
            guard generation == authGeneration, self.probeView === probeView, !Task.isCancelled else { return state }
            lastError = (error as? NativeAuthError)?.errorDescription ?? NativeAuthError.network.errorDescription
            if !StreamCoordinator.shared.phase.isActive {
                webLogin = nil
                apply(.signedOut)
            }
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

    /// Called when a webview reports it reached the site's post-login redirect.
    ///
    /// The site bounces through /auth/msa repeatedly while it settles, so this
    /// arrives in bursts. Checking on every one of them fills the diagnostics
    /// log with duplicates without ever learning anything new.
    func noteAuthRedirect() {
        if let last = lastRedirectNote, Date().timeIntervalSince(last) < 1.5 { return }
        lastRedirectNote = Date()
        log.info("auth", "site completed its Microsoft sign-in redirect")
        Task { await refresh(reason: "auth redirect") }
    }

    // MARK: - Signing out

    func signOut() async {
        guard !signingOut else { return }
        signingOut = true
        renewalRequired = false
        rejectedExpiry = ""
        loginReturned = false
        isChecking = true
        defer { signingOut = false; isChecking = false }
        log.info("auth", "signing out")
        NativeGameCards.shared.reset()
        CloudCatalogue.shared.reset()
        // The servers belong to the account that is leaving.
        CloudServers.shared.reset()
        NetworkCheck.shared.resetRegion()
        webLogin = nil
        accountExpiry = ""
        authGeneration &+= 1
        refreshTask?.cancel()
        refreshTask = nil
        endWatching()
        apply(.unknown)
        probeView?.stopLoading()
        probeView?.navigationDelegate = nil
        probeView?.removeFromSuperview()
        probeView = nil
        finishProbeLoad(success: false, detail: "sign-out")
        probeLoaded = false
        probeIndex = 0
        tokenSource = ""
        tokenExpires = ""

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

    /// The check could not be carried out. That is not the same as being
    /// signed out, and treating it as such is how a brief network failure at
    /// launch threw a signed-in user back to the sign-in screen with a valid
    /// session sitting in the data store. A session already known to be good
    /// is kept until a check actually says otherwise.
    private func applyUndetermined() {
        guard !state.isSignedIn else {
            log.warn("auth", "could not re-check the session; keeping the one we have")
            return
        }
        // The check could not be carried out, so the session is not known to
        // be gone - and showing the sign-in screen because the network
        // blinked is exactly how a player gets "logged out" with a session
        // still sitting in the data store. The state stays unknown, which
        // is the screen that says the answer is not in yet.
        log.warn("auth", "could not check the session; it is not known to be signed out")
    }

    private func authPayload(from result: Any?) -> [String: Any]? {
        guard let json = result as? String,
              let data = json.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// True when the probe answered "I could not read storage" instead of
    /// "there is no token", which are very different things.
    private func inconclusiveCheck() -> State {
        lastError = "Xbox session data was unavailable. Try again."
        lastCheck = Date()
        probeLoaded = false
        probeIndex = 0
        applyUndetermined()
        return state
    }

    private func advanceProbeCandidate() -> Bool {
        guard probeIndex + 1 < Self.probeCandidates.count else { return false }
        probeIndex += 1
        probeLoaded = false
        log.warn("auth", "session probe falling back to \(probeURL.path)")
        return true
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
            let request = URLRequest(url: probeURL, cachePolicy: .reloadIgnoringLocalCacheData)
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
        probeIndex = 0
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
