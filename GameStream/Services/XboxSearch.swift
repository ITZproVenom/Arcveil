import Foundation

/// A request owns a single hidden Xbox page. A delayed response from a
/// previous search (even for the same text) cannot finish its successor.
struct XboxSearch {
    struct Request: Identifiable {
        let id = UUID()
        let url: URL
    }
    private(set) var request: Request?
    private(set) var term = ""
    private(set) var games: [Game] = []
    private(set) var message = ""
    private(set) var revision = 0
    private var receivedCards = false

    mutating func reset() {
        let next = revision &+ 1
        self = XboxSearch()
        revision = next
    }

    mutating func start(_ text: String) {
        guard !text.isEmpty, request == nil || text != term else { return }
        if text != term { reset() }
        term = text
        message = ""
        receivedCards = false
        guard let url = SearchQuery.url(for: text) else {
            message = "Couldn’t prepare this search."
            return
        }
        request = Request(url: url)
    }

    mutating func cancel() {
        guard request != nil else { return }
        request = nil
        if games.isEmpty { message = "Live search paused" }
    }

    mutating func receive(id: UUID, url: URL, cards: [Game], status: String, error: String) {
        guard request?.id == id, SearchQuery.isSearchPage(url) else { return }
        if let returned = SearchQuery.returnedTerm(in: url),
           returned.caseInsensitiveCompare(term) != .orderedSame { return }
        if status == "results" || status == "complete" {
            receivedCards = receivedCards || !cards.isEmpty
            if !cards.isEmpty {
                let query = SearchQuery(term)
                var seen = Set(games.map { $0.id.uppercased() })
                let additions = cards.filter {
                    !seen.contains($0.id.uppercased()) && SearchTitleKey(game: $0).score(query) != nil
                        && seen.insert($0.id.uppercased()).inserted
                }
                if !additions.isEmpty {
                    games += additions
                    revision &+= 1
                }
            }
            if status == "results" { return }
        }
        finish(id: id, empty: status == "empty", error: error)
    }

    mutating func finish(id: UUID, empty: Bool = false, error: String = "") {
        guard request?.id == id else { return }
        request = nil
        guard games.isEmpty else { return }
        if empty || receivedCards { message = "No live matches" }
        else { message = error.isEmpty ? "Xbox search timed out" : error }
    }
}
