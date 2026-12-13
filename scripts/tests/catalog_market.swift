import Foundation

@main
struct CatalogMarketChecks {
    static func main() {
        let device = Locale(identifier: "en_IN")
        let local = CatalogMarket(.defaultRegion, locale: device)
        let japan = CatalogMarket(.japan, locale: device)
        precondition(local.code == "IN" && japan.code == "JP")
        let caches = CatalogRegion.allCases.map { CatalogMarket($0, locale: device).cacheName }
        precondition(Set(caches).count == caches.count)
        let first = Game(id: "9ABCDEF12345", title: "First")
        let second = Game(id: "9ABCDEF12346", title: "Second")
        let departed = Game(id: "9ABCDEF12347", title: "Departed")
        let refreshed = Game(id: second.id.lowercased(), title: "Refreshed")
        let cached = [departed, second, first]
        for incomplete in [true, false] {
            let result = CatalogMarket.reconcile(ids: [first.id.lowercased(), second.id, first.id],
                fresh: [refreshed], cached: cached, incomplete: incomplete)
            precondition(result == (incomplete ? [first, refreshed, departed] : [first, refreshed]))
        }
        print("catalog markets, cache separation and partial detail preservation passed")
    }
}
