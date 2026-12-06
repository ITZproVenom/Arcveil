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
        let path = url.path.lowercased()
        if path == "/migration/clear", awaitingLegacyHome { return .allow }
        // Allow the site's authentication callback; it is not a player route.
        if path.hasPrefix("/auth/") { return .allow }
        if path.hasPrefix("/login") || path.hasPrefix("/signin") { return .allow }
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
        let components = url.path.split(separator: "/").map { $0.lowercased() }
        guard components == ["play"] || (components.count == 2 && components[1] == "play") else { return false }
        awaitingLegacyHome = false
        return true
    }
}
