import SwiftUI
import WebKit

/// The only visible WebKit surface. A route is always an Xbox/Microsoft
/// sign-in entry point, never a game URL. No script message handlers.
struct XboxSignInWebView: UIViewRepresentable {
    let route: XboxSignInRoute
    let reloadToken: Int
    let onMicrosoftLanding: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView(frame: .zero, configuration: XboxAuth.makeConfiguration(isPrivate: route == .privatePairing))
        view.customUserAgent = XboxAuth.userAgent
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onMicrosoftLanding = onMicrosoftLanding
        guard coordinator.reloadToken != reloadToken else { return }
        coordinator.closePopups()
        coordinator.reloadToken = reloadToken
        let url = route.url
        Task { @MainActor [weak view, weak coordinator] in
            guard let rules = await XboxAuth.loginRules(), let view, let coordinator,
                  coordinator.reloadToken == reloadToken, view.navigationDelegate === coordinator else { return }
            XboxAuth.shared.attachLoginView(view)
            let content = view.configuration.userContentController
            content.removeAllContentRuleLists()
            content.add(rules)
            view.load(URLRequest(url: url))
        }
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        XboxAuth.shared.detachLoginView(view)
        coordinator.closePopups()
        coordinator.onMicrosoftLanding = nil
        view.navigationDelegate = nil
        view.uiDelegate = nil
        view.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var reloadToken: Int?
        var onMicrosoftLanding: (() -> Void)?
        private var popups = [WKWebView]()

        func closePopups() {
            for view in popups.reversed() { webViewDidClose(view) }
        }

        private func allowed(_ url: URL?) -> Bool {
            guard let url else { return false }
            if url.absoluteString == "about:blank" { return true }
            guard url.scheme == "https", let host = url.host?.lowercased(),
                  url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return false }
            let domains = ["xbox.com", "xboxlive.com", "live.com", "microsoft.com", "microsoftonline.com",
                           "msauth.net", "msftauth.net", "accountservices.passport.net"]
            guard domains.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { return false }
            let path = url.path.lowercased()
            return !path.contains("/launch/") && !path.contains("/games/") && !path.contains("/sessions/")
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let permitted = action.targetFrame?.isMainFrame == false || allowed(action.request.url)
            decisionHandler(permitted ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            XboxAuth.shared.loginNavigationStarted(webView)
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            XboxAuth.shared.loginDocumentLoaded(webView)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let url = webView.url, allowed(url) else { return }
            if XboxSessionPolicy.accountLanding(url) { onMicrosoftLanding?() }
            XboxAuth.shared.loginDocumentLoaded(webView)
        }

        // Keep passkey popups in their original WebAuthn context.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            guard action.targetFrame == nil, allowed(action.request.url) else { return nil }
            let popup = WKWebView(frame: webView.bounds, configuration: configuration)
            popup.customUserAgent = webView.customUserAgent
            popup.navigationDelegate = self
            popup.uiDelegate = self
            popup.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            webView.addSubview(popup)
            popups.append(popup)
            return popup
        }

        func webViewDidClose(_ webView: WKWebView) {
            guard let index = popups.firstIndex(where: { $0 === webView }) else { return }
            webView.navigationDelegate = nil
            webView.uiDelegate = nil
            webView.stopLoading()
            webView.removeFromSuperview()
            popups.remove(at: index)
        }
    }
}
