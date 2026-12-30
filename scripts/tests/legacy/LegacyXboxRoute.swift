import Foundation

/// One migration recovery per explicit legacy launch. No infinite cross-origin
/// bouncing, and never touch the modern player unless legacy was requested.
struct LegacyXboxRoute {
    enum Decision: Equatable {
        case allow
        case reset
        case unavailable
    }

    // Upstream Better xCloud's documented opt-out URL (redphx, 2026-11-07).
    // The endpoint returns to the legacy home before we reopen the chosen game.
    static let resetURL = URL(string: "https://play.xbox.com/migration/clear?=returnUrl=https://www.xbox.com/play")!

    private(set) var resetAttempted = false
    private(set) var awaitingLegacyHome = false

    mutating func decide(_ url: URL) -> Decision {
        guard url.scheme == "https", url.host == "play.xbox.com" else { return .allow }
        let parts = Self.routeComponents(url)
        if parts == ["migration", "clear"], awaitingLegacyHome { return .allow }
        // Authentication can be localized and may omit the final slash.
        // Do not mistake that navigation for a migration back to the preview.
        if let first = parts.first, ["auth", "login", "signin"].contains(first) {
            return .allow
        }
        return requestReset()
    }

    mutating func requestReset() -> Decision {
        if resetAttempted { return .unavailable }
        resetAttempted = true
        awaitingLegacyHome = true
        return .reset
    }

    mutating func consumeLegacyHome(_ url: URL) -> Bool {
        guard awaitingLegacyHome, url.scheme == "https", url.host == "www.xbox.com" else { return false }
        guard Self.routeComponents(url) == ["play"] else { return false }
        awaitingLegacyHome = false
        return true
    }

    // A migration may return directly to the requested title rather than home.
    // In that case do not reload the game a second time.
    mutating func consumeLegacyLaunch(_ url: URL, target: URL) -> Bool {
        guard awaitingLegacyHome, url.scheme == "https", url.host == "www.xbox.com",
              target.host == "www.xbox.com", target.scheme == "https" else { return false }
        let parts = Self.routeComponents(url)
        let expected = Self.routeComponents(target)
        guard parts.count == 4, expected.count == 4,
              parts.prefix(2).elementsEqual(["play", "launch"]),
              expected.prefix(2).elementsEqual(["play", "launch"]),
              parts.last == expected.last else { return false }
        awaitingLegacyHome = false
        return true
    }

    enum FailureAction { case ignore, standard, report }

    /// Only consulted on the legacy site. WebKit may
    /// report the redirect we cancelled without a WKNavigation. A failed
    /// reset itself, in contrast, should immediately retry the same title
    /// on the current site. Never depend on the device's display language.
    func failure(domain: String, code: Int, hasNavigation: Bool) -> FailureAction {
        if domain == "WebKitErrorDomain" && code == 102 {
            if resetAttempted && !hasNavigation { return .ignore }
            return .standard
        }
        if awaitingLegacyHome { return .standard }
        return .report
    }

    mutating func settled(_ page: URL) -> Decision {
        if Self.isLegacyStore(page) { return requestReset() }
        return decide(page)
    }

    static func isLegacyStore(_ url: URL) -> Bool {
        guard url.scheme == "https", url.host == "www.xbox.com" else { return false }
        let parts = routeComponents(url)
        return parts.count == 4 && parts.prefix(2).elementsEqual(["play", "games"])
    }

    private static func routeComponents(_ url: URL) -> [String] {
        var parts = url.path.split(separator: "/").map { $0.lowercased() }
        if let first = parts.first,
           first.range(of: #"^[a-z]{2,3}(?:-[a-z0-9]{2,8}){1,2}$"#, options: .regularExpression) != nil {
            parts.removeFirst()
        }
        return parts
    }
}
