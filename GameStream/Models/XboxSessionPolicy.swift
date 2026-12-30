import Foundation

/// Xbox owns the session. Arcveil only observes readiness on the Play origin.
enum XboxSignInRoute: String, CaseIterable, Identifiable {
    case microsoft, xbox, code, privatePairing
    var isPairing: Bool { self == .code || self == .privatePairing }
    var id: String { rawValue }
    var url: URL {
        switch self {
        case .xbox: XboxSessionPolicy.play
        case .microsoft: XboxSessionPolicy.microsoft
        case .code, .privatePairing: XboxSessionPolicy.pairing
        }
    }
}

/// Public routing and freshness checks for the web account.
enum XboxSessionPolicy {
    static let play = URL(string: "https://play.xbox.com/")!
    static let microsoft = URL(string: "https://login.live.com/")!
    static let pairing = URL(string: "https://play.xbox.com/auth/device-code")!

    // The official Microsoft device approval page behind xbox.com/tvsetup.
    // Never use a URL supplied by web content to present a system auth sheet.
    static let passkeyVerification = URL(string: "https://www.microsoft.com/link")!
    static let verification = URL(string: "https://www.xbox.com/tvsetup")!

    static func isPlayOrigin(_ url: URL?) -> Bool {
        guard let url else { return false }
        return url.scheme?.lowercased() == "https" && url.host?.lowercased() == "play.xbox.com"
            && url.user == nil && url.password == nil && (url.port == nil || url.port == 443)
    }

    static func accountLanding(_ url: URL) -> Bool {
        guard url.scheme == "https", url.host == "account.microsoft.com",
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return false }
        let path = url.path.lowercased()
        return path.isEmpty || path == "/" || path.range(of: "^/[a-z]{2}-[a-z]{2}/?$", options: .regularExpression) != nil
    }

    static func expiry(_ text: String) -> Date? {
        if let stamp = Double(text), stamp.isFinite {
            return Date(timeIntervalSince1970: stamp < 1e12 ? stamp : stamp / 1000)
        }
        guard !text.isEmpty else { return nil }
        let parser = ISO8601DateFormatter()
        if let date = parser.date(from: text) { return date }
        parser.formatOptions.insert(.withFractionalSeconds)
        return parser.date(from: text)
    }

    static func checkBeforePlay(lastCheck: Date?, expires: String, now: Date = Date()) -> Bool {
        guard let lastCheck else { return true }
        let age = now.timeIntervalSince(lastCheck)
        if age >= 6 * 3600 || age < 0 { return true }
        guard let end = expiry(expires) else { return age > 300 }
        return end <= now || (age > 30 && end.timeIntervalSince(now) < 180)
    }

    static func asksForLogin(_ message: String) -> Bool {
        let text = message.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.contains("sign in required") ||
            (text.contains("session has expired") && text.contains("sign in")) ||
            text.contains("sign in again to continue streaming")
    }
}
