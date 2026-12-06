import Foundation

@main
struct LegacyRouteChecks {
    static func main() {
        func url(_ text: String) -> URL { URL(string: text)! }
        var route = LegacyXboxRoute()
        precondition(route.decide(url("https://www.xbox.com/en-US/play/launch/game/ID")) == .allow)
        precondition(route.decide(url("https://login.live.com/login.srf")) == .allow)
        precondition(route.decide(url("https://play.xbox.com/auth/msa")) == .allow)
        precondition(route.decide(url("https://play.xbox.com/stream/ID/game")) == .reset)
        precondition(route.decide(LegacyXboxRoute.resetURL) == .allow)
        precondition(!route.consumeLegacyHome(url("https://www.xbox.com/en-US/play/games/game/ID")))
        precondition(route.consumeLegacyHome(url("https://www.xbox.com/en-US/play")))
        precondition(!route.consumeLegacyHome(url("https://www.xbox.com/play")))
        precondition(route.decide(url("https://play.xbox.com/")) == .unavailable)
        var fresh = LegacyXboxRoute()
        precondition(fresh.decide(url("https://play.xbox.com/")) == .reset)
        var store = LegacyXboxRoute()
        precondition(store.requestReset() == .reset)
        precondition(store.requestReset() == .unavailable)
        print("legacy migration route checks passed")
    }
}
