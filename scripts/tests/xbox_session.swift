import Foundation

@main
struct XboxSessionTests {
    static func main() {
        typealias Session = XboxSessionPolicy
        for url in ["https://play.xbox.com/", "https://play.xbox.com:443/auth/msa", "https://play.xbox.com/auth/device-code"] {
            precondition(Session.isPlayOrigin(URL(string: url)))
        }
        for url in ["about:blank", "https://login.live.com/", "https://www.xbox.com/",
                    "https://play.xbox.com.invalid/", "http://play.xbox.com/", "https://play.xbox.com:9000/",
                    "https://user@play.xbox.com/"] {
            precondition(!Session.isPlayOrigin(URL(string: url)))
        }
        precondition(!Session.isPlayOrigin(nil))
        precondition(XboxSignInRoute.microsoft.url.absoluteString == "https://login.live.com/")
        precondition(!Session.isPlayOrigin(XboxSignInRoute.microsoft.url))
        precondition(!Session.accountLanding(XboxSignInRoute.microsoft.url))
        precondition(!Session.accountLanding(URL(string: "https://login.live.com/ppsecure/post.srf")!))
        precondition(XboxSignInRoute.xbox.url.absoluteString == "https://play.xbox.com/")
        precondition(XboxSignInRoute.code.url == Session.pairing && XboxSignInRoute.privatePairing.url == Session.pairing)
        precondition(Session.pairing.absoluteString == "https://play.xbox.com/auth/device-code")
        precondition(Session.passkeyVerification.absoluteString == "https://www.microsoft.com/link")
        precondition(Session.verification.absoluteString == "https://www.xbox.com/tvsetup")
        for path in ["", "/", "/en-US/", "/en-in"] {
            precondition(Session.accountLanding(URL(string: "https://account.microsoft.com" + path)!))
        }
        for url in ["http://account.microsoft.com", "https://account.microsoft.com.example", "https://user@account.microsoft.com", "https://account.microsoft.com:8443", "https://account.microsoft.com/security"] {
            precondition(!Session.accountLanding(URL(string: url)!))
        }
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let recent = now.addingTimeInterval(-60)
        let future = "1700000900"
        for text in [future, "1700000900000", "2023-11-14T22:28:20Z", "2023-11-14T22:28:20.000Z"] {
            precondition(Session.expiry(text) == now.addingTimeInterval(900))
            precondition(!Session.checkBeforePlay(lastCheck: recent, expires: text, now: now))
        }
        precondition(Session.checkBeforePlay(lastCheck: nil, expires: future, now: now))
        precondition(Session.checkBeforePlay(lastCheck: now.addingTimeInterval(-259200), expires: future, now: now))
        precondition(Session.checkBeforePlay(lastCheck: recent, expires: "1700000020", now: now))
        precondition(!Session.checkBeforePlay(lastCheck: now, expires: "1700000020", now: now))
        precondition(Session.checkBeforePlay(lastCheck: now, expires: "1699999999", now: now))
        precondition(Session.checkBeforePlay(lastCheck: now.addingTimeInterval(-301), expires: "bad", now: now))
        precondition(Session.asksForLogin("Sign in required\nYour session has expired. Please sign in again to continue streaming."))
        precondition(Session.asksForLogin("SIGN IN\n REQUIRED"))
        precondition(!Session.asksForLogin("Session has expired due to inactivity."))
        precondition(!Session.asksForLogin("Frame load interrupted"))
        print("Xbox sign-in routes, freshness and recovery conditions passed")
    }
}
