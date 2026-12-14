import Foundation

@main
struct LegacyRouteChecks {
    static func main() {
        func url(_ text: String) -> URL { URL(string: text)! }
        var route = LegacyXboxRoute()
        precondition(route.decide(url("https://www.xbox.com/en-US/play/launch/game/ID")) == .allow)
        precondition(route.decide(url("https://login.live.com/login.srf")) == .allow)
        precondition(route.decide(url("https://play.xbox.com/auth/msa")) == .allow)
        precondition(route.decide(url("https://play.xbox.com/en-IN/auth/msa")) == .allow)
        precondition(route.decide(url("https://play.xbox.com/signin")) == .allow)
        precondition(!route.resetAttempted)
        precondition(route.decide(url("https://play.xbox.com/stream/ID/game")) == .reset)
        precondition(route.decide(LegacyXboxRoute.resetURL) == .allow)
        precondition(!route.consumeLegacyHome(url("https://www.xbox.com/en-US/play/games/game/ID")))
        precondition(!route.consumeLegacyHome(url("https://www.xbox.com/unrelated/play")))
        precondition(route.consumeLegacyHome(url("https://www.xbox.com/en-US/play")))
        precondition(!route.consumeLegacyHome(url("https://www.xbox.com/play")))
        precondition(route.decide(url("https://play.xbox.com/")) == .unavailable)
        var fresh = LegacyXboxRoute()
        precondition(fresh.decide(url("https://play.xbox.com/")) == .reset)
        var store = LegacyXboxRoute()
        let product = url("https://www.xbox.com/en-IN/play/games/game/ID")
        precondition(store.settled(product) == .reset)
        precondition(store.settled(product) == .unavailable)
        // Policy callback before or after the replacement begins, followed by
        // either a working game or a real failure of the replacement.
        let webKit = "WebKitErrorDomain"
        var replacement = LegacyXboxRoute()
        precondition(replacement.failure(domain: webKit, code: 102, hasNavigation: true) == .standard)
        precondition(replacement.failure(domain: "Unrelated", code: 102, hasNavigation: true) == .report)
        precondition(replacement.failure(domain: NSURLErrorDomain, code: -1009, hasNavigation: true) == .report)
        precondition(replacement.decide(url("https://play.xbox.com/stream/ID/game")) == .reset)
        precondition(replacement.failure(domain: webKit, code: 102, hasNavigation: false) == .ignore)
        precondition(replacement.failure(domain: webKit, code: 102, hasNavigation: true) == .standard)
        precondition(replacement.failure(domain: NSURLErrorDomain, code: -1001, hasNavigation: true) == .standard)
        precondition(replacement.consumeLegacyHome(url("https://www.xbox.com/en-US/play")))
        precondition(replacement.failure(domain: webKit, code: 102, hasNavigation: false) == .ignore)
        precondition(replacement.failure(domain: NSURLErrorDomain, code: -1009, hasNavigation: true) == .report)
        precondition(replacement.settled(product) == .unavailable)
        var direct = LegacyXboxRoute()
        let target = url("https://www.xbox.com/en-US/play/launch/game/ID")
        precondition(direct.requestReset() == .reset)
        precondition(!direct.consumeLegacyLaunch(url("https://www.xbox.com/en-IN/play/launch/game/OTHER"), target: target))
        precondition(direct.consumeLegacyLaunch(url("https://www.xbox.com/en-IN/play/launch/renamed/id"), target: target))
        precondition(!direct.awaitingLegacyHome)
        precondition(!direct.consumeLegacyHome(url("https://www.xbox.com/play")))
        precondition(LegacyXboxRoute.isLegacyStore(url("https://www.xbox.com/en-IN/play/games/game/ID")))
        precondition(!LegacyXboxRoute.isLegacyStore(url("https://www.xbox.com/unrelated/play/games/game/ID")))
        precondition(!LegacyXboxRoute.isLegacyStore(url("https://play.xbox.com/play/games/game/ID")))
        print("legacy migration route checks passed")
    }
}
