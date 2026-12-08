import Foundation

@main
struct SearchMatcherChecks {
    static func main() {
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
        print("title, abbreviation, accent, sequel and unrelated-result checks passed")
    }
}
