import AppKit
import WebKit

// Use WebKit's actual page and isolated content worlds, without contacting
// Microsoft or Xbox. All data lives in a temporary store on a reserved origin.
@main
struct LoginWebKitTest {
    @MainActor
    static func main() {
        _ = NSApplication.shared
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
            print("Timed out checking the login page")
            exit(1)
        }
        Task { @MainActor in
            do {
                try await exerciseLogin()
                print("WebKit confirmed the isolated login handoff and rejected a redirect")
                exit(0)
            } catch {
                print("Login handoff failed", error)
                exit(1)
            }
        }
        RunLoop.main.run()
    }

    @MainActor
    static func exerciseLogin() async throws {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 390, height: 800), configuration: config)
        let origin = "https://login.arcveil.invalid"
        view.loadHTMLString("<!doctype html><body id='fixture'></body>", baseURL: URL(string: origin + "/"))
        for _ in 0..<150 {
            if let loaded = try? await view.evaluateJavaScript("document.body?.id") as? String, loaded == "fixture" { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let stub = #"""
        const fetch = async (address, options) => {
            const body = JSON.parse(options.body);
            if (body.token !== 'synthetic-account-only-in-webkit' ||
                address !== 'https://xgpuweb.gssv-play-prod.xboxlive.com/v2/login/user') throw Error();
            return {ok:true, status:200, json:async () => ({
                gsToken:'synthetic-cloud', durationInSeconds:300,
                offeringSettings:{regions:[{name:'us', baseUri:'https://us.gssv-play-prod.xboxlive.com'}]}
            })};
        };
        """#
        func read(_ source: String) async throws -> NativeLogin? {
            let report = try await WebScripts.loginReport(in: view, body: stub + "\n" + source)
            precondition(!report.contains("synthetic-account-only-in-webkit"))
            return try NativeAuthProtocol.webLogin(from: report)
        }
        let body = WebScripts.loginBody.replacingOccurrences(of: "https://play.xbox.com", with: origin)
        do {
            _ = try await WebScripts.loginReport(in: view, body: "return undefined;")
            preconditionFailure("A missing WebKit result cannot confirm a login")
        } catch NativeAuthError.response {}
        let pending = try await read(body)
        precondition(pending == nil)
        _ = try await view.evaluateJavaScript(#"""
        localStorage.setItem('xboxcom_xbl_user_info', JSON.stringify({
            gamertag:'Fixture', tokens:{'http://gssv.xboxlive.com/':{
                token:'synthetic-account-only-in-webkit', expiration: Date.now()+300000
            }}
        }));
        true;
        """#)
        let ignored = try await read(WebScripts.loginBody)
        precondition(ignored == nil)
        let login = try await read(body)
        precondition(login?.gamertag == "Fixture" && login?.token == "synthetic-cloud")
    }
}
