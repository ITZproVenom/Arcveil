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
        precondition(store.requestReset() == .reset)
        precondition(store.requestReset() == .unavailable)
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
