import Foundation

@main
struct DiscoveryTests {
    static func main() throws {
        let old = Data(#"{"id":"abc","slug":"arc","title":"Arc","genre":"Cloud","tagline":""}"#.utf8)
        let legacy = try JSONDecoder().decode(Game.self, from: old)
        precondition(legacy.discovery == nil)
        var sample = Game(id: "entry", title: "First", genre: "RPG")
        sample.discovery = Game.Discovery(product: [
            "Properties": ["Attributes": [["Name":"XblOnlineCoop"], ["Name":"SinglePlayer"]], "ProductGroupId":"TEAM"],
            "MarketProperties": [["OriginalReleaseDate":"2025-03-14T00:00:00Z", "UsageData":[
                ["AggregateTimeSpan":"7Days","AverageRating":1.0,"RatingCount":8],
                ["AggregateTimeSpan":"AllTime","AverageRating":4.7,"RatingCount":222]
            ]]]
        ], genres: ["Action","RPG"])
        precondition(sample.discovery?.releaseDay == "2025-03-14")
        precondition(GameFilter.coop.accepts(sample) && GameFilter.solo.accepts(sample))
        precondition(!GameFilter.multiplayer.accepts(sample) && GameFilter.rated.accepts(sample))
        let copy = try JSONDecoder().decode(Game.self, from: JSONEncoder().encode(sample))
        precondition(copy == sample)

        var games = [Game]()
        let genres = ["RPG","Shooter","Adventure","Fighting","Sports","Simulation","Horror"]
        for n in 0..<4200 {
            var game = Game(id: "P\(n)", title: "World \(n)", genre: genres[n % genres.count])
            var info = Game.Discovery()
            info.pass = n % 3 == 0
            info.free = n % 6 == 0
            info.modes = n % 4 == 0 ? ["XblOnlineCoop"] : ["SinglePlayer"]
            info.releaseDay = "2025-02-" + String(format: "%02d", n % 28 + 1)
            info.rating = n % 5 == 0 ? 4.6 : 3
            info.votes = 500
            game.discovery = info
            games.append(game)
        }
        var variant = Game(id: "edition", title: "World 0 Deluxe Edition", genre: "RPG")
        variant.discovery = games[0].discovery
        var bundle = Game(id: "different", title: "First and friends", genre: "RPG")
        bundle.discovery = sample.discovery
        var future = Game(id: "future", title: "Tomorrow")
        future.discovery = Game.Discovery()
        future.discovery?.releaseDay = "2030-01-01"
        games += [sample, variant, bundle, future, legacy]
        let start = Date()
        let index = DiscoveryIndex(games: games + [Game(id:"p0", title:"duplicate")])
        let indexed = Date()
        precondition(index.count == games.count)
        precondition(index.results(term: "", options: .init()).count == games.count)
        let byGenre = index.results(term: "", options: .init(genre: "Action", order: .title))
        precondition(byGenre == [sample, bundle])
        precondition(index.genres.first(where: { $0.id == "Action" })?.count == byGenre.count)
        let local = index.results(term: "world 0", options: .init())
        precondition(local.map(\.id) == ["P0", "edition"])
        let filtered = index.results(term: "world", options: .init(genre: "RPG", filter: .coop))
        precondition(!filtered.isEmpty && filtered.allSatisfy { $0.genre == "RPG" && GameFilter.coop.accepts($0) })
        let personal = HomeSelections(queue: [games[0]], recents: [games[0],games[1]], pins: [games[1]],
                                      favorites: [sample, games[0]], played: ["P2"])
        let day = "2026-12-01"
        let first = index.home(personal, day: day, shuffle: 0)
        let second = index.home(personal, day: day, shuffle: 1, previous: first.suggestedIDs)
        precondition(first.lead == games[0])
        precondition(Set(first.saved.map(\.id)) == Set(["P1", "entry"]))
        precondition(first.shelves.count >= 7)
        precondition(first.suggestedIDs == index.home(personal, day: day, shuffle: 0).suggestedIDs)
        precondition(first.suggestedIDs != index.home(personal, day: "2026-12-02", shuffle: 0).suggestedIDs)
        precondition(first.suggestedIDs.intersection(second.suggestedIDs).isEmpty)
        for feed in [first,second] {
            let picks = feed.shelves.flatMap(\.games)
            precondition(Set(picks.map(\.id)).count == picks.count)
            precondition(feed.suggestedIDs.isDisjoint(with: ["P0","P1","P2","ENTRY","EDITION","DIFFERENT","FUTURE"]))
            precondition(feed.shelves.first(where: { $0.id == "coop" })!.games.allSatisfy(GameFilter.coop.accepts))
            precondition(feed.shelves.first(where: { $0.id == "free" })!.games.allSatisfy(GameFilter.free.accepts))
            precondition(feed.shelves.first(where: { $0.id == "rated" })!.games.allSatisfy(GameFilter.rated.accepts))
        }
        // A scarce shelf must not force repeats during an otherwise fresh shuffle.
        var thin = Array(games.prefix(210))
        for n in thin.indices { thin[n].discovery?.free = n < 4 }
        let limited = DiscoveryIndex(games: thin)
        let rotation = limited.home(.init(), day: day, shuffle: 0)
        let next = limited.home(.init(), day: day, shuffle: 1, previous: rotation.suggestedIDs)
        precondition(rotation.suggestedIDs.isDisjoint(with: next.suggestedIDs))
        precondition(next.suggestedIDs.count >= 30)
        let related = index.related(to: games[0])
        precondition(related.count == 12 && !related.contains(variant) && !related.contains(games[0]))
        precondition(related != index.related(to: games[7]))
        precondition(DiscoveryIndex().home(.init(), day: day, shuffle: 0).lead == nil)
        let sparse = DiscoveryIndex(games: [legacy]).home(.init(), day: day, shuffle: 0)
        precondition(sparse.lead == legacy && sparse.shelves.isEmpty)
        let elapsed = Date()
        for i in 1...12 {
            let results = index.results(term: "world \(i)", options: .init())
            precondition(results.first?.id == "P\(i)")
        }
        print("Discovery passed for \(index.count) games. Index \(Int(indexed.timeIntervalSince(start)*1000))ms, 12 searches \(Int(-elapsed.timeIntervalSinceNow*1000))ms")

        var live = XboxSearch()
        live.start("World 0")
        let firstRequest = live.request!
        live.cancel()
        live.start("World 0")
        let current = live.request!
        live.receive(id: firstRequest.id, url: firstRequest.url, cards: [variant], status: "complete", error: "")
        live.receive(id: current.id, url: SearchQuery.url(for: "Other")!, cards: [variant], status: "complete", error: "")
        precondition(live.games.isEmpty && live.request?.id == current.id)
        live.receive(id: current.id, url: current.url, cards: [variant,variant,games[1]], status: "results", error: "")
        let revision = live.revision
        live.receive(id: current.id, url: current.url, cards: [variant], status: "results", error: "")
        precondition(live.revision == revision)
        live.receive(id: current.id, url: current.url, cards: [games[0]], status: "complete", error: "")
        precondition(live.games.count == 2 && live.request == nil)
        precondition(index.results(term: "World 0", options: .init(), extra: live.games) == local)
        live.reset()
        live.start("abc")
        live.finish(id: live.request!.id)
        precondition(live.request == nil && live.games.isEmpty && !live.message.isEmpty)
        print("Live cancellation, retry, virtualized results, timeout and stale response checks passed")
    }
}
