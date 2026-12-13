import Foundation

@main
struct SearchMatcherChecks {
    static func main() {
        let wuxia = Game(id: "9N76QGDS5GJR", title: "Where Winds Meet")
        precondition(wuxia.matchesSearch("Where winds meet"))
        precondition(SearchTitleKey.ranked([wuxia], for: "where winds meet").first?.id == wuxia.id)
        let sixth = Game(id: "9ABCDEF12345", title: "Grand Theft Auto VI")
        let fifth = Game(id: "9ABCDEF12346", title: "Grand Theft Auto V")
        let other = Game(id: "9ABCDEF12347", title: "Battlefield 6")
        for query in ["GTA VI", "GTA 6", "GTA6", "grand theft auto vi", "Grand Theft", "9abcdef12345"] {
            precondition(sixth.matchesSearch(query), query)
        }
        for query in ["GTA VI", "GTA6", "Grand Theft Auto VI"] {
            precondition(!fifth.matchesSearch(query), query)
            precondition(!other.matchesSearch(query), query)
        }
        precondition(!sixth.matchesSearch(" "))
        precondition(Game(id: "9ABCDEF12348", title: "Pokémon Legends").matchesSearch("pokemon"))
        precondition(!Game(id: "9ABCDEF12349", title: "Racing 60").matchesSearch("Racing 6"))
        let cached = Game(id: sixth.id.lowercased(), title: "Grand Theft Auto VI Bundle")
        let combined = SearchTitleKey.ranked([cached, sixth, fifth], for: sixth.title)
        precondition(combined == [sixth])
        let card = Game(id: sixth.id.lowercased(), title: sixth.title)
        precondition(SearchTitleKey.ranked([sixth, card], for: "GTA6") == [sixth])
        let racing = Game(id: "9ABCDEF12340", title: "Forza Horizon 5")
        let results = SearchTitleKey.ranked([other, fifth, sixth, sixth, racing], for: "GTA VI")
        precondition(results.map(\.id) == [sixth.id])
        let edition = Game(id: "9ABCDEF12341", title: "Grand Theft Auto VI Deluxe Edition")
        precondition(SearchTitleKey.ranked([edition, sixth], for: "Grand Theft Auto VI").first?.id == sixth.id)
        precondition(!SearchQuery.looksLikeRawProductCode("Battlefield6"))
        precondition(!SearchQuery.looksLikeRawProductCode("BATTLEFIELD6"))
        precondition(SearchQuery.looksLikeRawProductCode("9nv0zmv5gb11"))
        precondition(SearchQuery.looksLikeRawProductCode("BT5P2X999VH2"))
        let url = SearchQuery.url(for: "A+B & Pokémon")!
        precondition(url.absoluteString.contains("%2B"))
        precondition(SearchQuery.returnedTerm(in: url) == "A+B & Pokémon")
        precondition(SearchQuery.returnedTerm(in: URL(string: "https://play.xbox.com/search?q=Test+Game")!) == "Test Game")
        precondition(SearchQuery.isSearchPage(URL(string: "https://www.xbox.com/en-IN/play/search?q=Halo")!))
        precondition(SearchQuery.isSearchPage(URL(string: "https://play.xbox.com/search?q=Halo")!))
        precondition(!SearchQuery.isSearchPage(URL(string: "https://www.xbox.com/other/search?q=Halo")!))
        precondition(!SearchQuery.isSearchPage(URL(string: "https://xbox.com.evil.example/search")!))
        print("title ranking, deduplication, accents, sequel, query encoding and route checks passed")
    }
}
