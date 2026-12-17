import Foundation

/// A game as shown anywhere in the app.
///
/// `Game` is deliberately self-contained: title, art, and launch identity all
/// travel together. 1.x stored only an ID in favourites and recents and looked
/// the rest up in the live catalog, so anything missing from today's Game Pass
/// response silently vanished from the user's own library. Keeping a full copy
/// means the library is readable offline and never loses entries.
struct Game: Identifiable, Hashable, Codable, Sendable {
    let id: String
    var slug: String
    var title: String
    var tagline: String
    var genre: String
    var posterURL: URL?
    var heroURL: URL?

    // Optional so existing offline libraries, favorites and launch links still decode.
    var discovery: Discovery?
    struct Discovery: Hashable, Codable, Sendable {
        var group: String?
        var categories: [String] = []
        var modes: [String] = []
        var releaseDay: String?
        var rating: Double?
        var votes = 0
        var pass = false
        var free = false
    }

    init(id: String, slug: String = "", title: String, tagline: String = "",
         genre: String = "Cloud", posterURL: URL? = nil, heroURL: URL? = nil) {
        self.id = id
        self.slug = slug.isEmpty ? Game.slugify(title) : slug
        self.title = title
        self.tagline = tagline
        self.genre = genre
        self.posterURL = posterURL
        self.heroURL = heroURL
    }

    /// A saved launch can predate the display catalog reply. Borrow art
    /// only for the same product, keeping the saved launch identity intact.
    func coverURL(using current: Game?, wide: Bool = false) -> URL? {
        let live = current.flatMap { matches(id: $0.id) ? $0 : nil }
        if wide { return live?.heroURL ?? heroURL ?? live?.posterURL ?? posterURL }
        return live?.posterURL ?? posterURL ?? live?.heroURL ?? heroURL
    }

    /// The page that starts the stream. Xbox redirects to the right locale.
    ///
    /// The stream player lives on play.xbox.com now: www.xbox.com/play/launch
    /// redirects to the store page (/play/games), which never starts a stream,
    /// while play.xbox.com/play/launch routes to the /stream/<id>/<slug>
    /// player. Verified against the live site on 2026-11-12.
    var launchURL: URL? {
        let safeSlug = slug.isEmpty ? id.lowercased() : slug
        return URL(string: "https://play.xbox.com/play/launch/\(safeSlug)/\(id)")
    }

    /// The original Xbox client is the only client Better xCloud 6.x supports.
    var legacyLaunchURL: URL? {
        let safeSlug = slug.isEmpty ? id.lowercased() : slug
        return URL(string: "https://www.xbox.com/en-US/play/launch/\(safeSlug)/\(id)")
    }

    var storeURL: URL? {
        let safeSlug = slug.isEmpty ? id.lowercased() : slug
        return URL(string: "https://www.xbox.com/play/games/\(safeSlug)/\(id)")
    }

    static func slugify(_ value: String) -> String {
        var result = ""
        var pendingDash = false
        for scalar in value.lowercased().unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                result.unicodeScalars.append(scalar)
                pendingDash = false
            } else if !pendingDash && !result.isEmpty {
                result.append("-")
                pendingDash = true
            }
        }
        return result.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    /// Product IDs are case-insensitive in Microsoft's catalog responses.

    func matchesSearch(_ query: String) -> Bool {
        SearchTitleKey(game: self).score(SearchQuery(query)) != nil
    }

    func matches(id other: String) -> Bool {
        id.caseInsensitiveCompare(other) == .orderedSame
    }
}

/// A normalized query is built once, not once for every catalog title.
struct SearchQuery: Sendable {
    let raw: String
    let words: [String]

    init(_ text: String) {
        raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        words = Self.tokens(raw)
    }

    private static let romans = ["ii": "2", "iii": "3", "iv": "4", "v": "5", "vi": "6",
                      "vii": "7", "viii": "8", "ix": "9", "x": "10"]

    static func tokens(_ text: String) -> [String] {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).lowercased()
        var words: [String] = []
        var token = ""
        for character in folded {
            if !character.isLetter && !character.isNumber {
                if !token.isEmpty { words.append(token); token = "" }
                continue
            }
            if let previous = token.last, previous.isNumber != character.isNumber {
                words.append(token)
                token = ""
            }
            token.append(character)
        }
        if !token.isEmpty { words.append(token) }
        // Avoid turning a standalone X or V into a number. A numeral in a
        // sequel title is normalized after the first word.
        return words.enumerated().map { index, word in
            index > 0 ? (romans[word] ?? word) : word
        }
    }

    /// A raw search word can coincidentally look like a product ID (for
    /// example, Battlefield6). Only offer an unknown-code shortcut for
    /// strongly code-shaped input. Pasted Xbox links are handled separately.
    static func looksLikeRawProductCode(_ text: String) -> Bool {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.utf8.count == 12,
              clean.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }),
              clean.filter({ $0.isNumber }).count >= 2,
              clean.contains(where: { $0.isLetter }) else { return false }
        return clean.first?.isNumber == true || clean == clean.uppercased()
    }

    static func url(for text: String) -> URL? {
        var components = URLComponents(string: "https://www.xbox.com/play/search")
        components?.queryItems = [URLQueryItem(name: "q", value: text)]
        // Foundation leaves literal + unescaped, but web form decoders
        // interpret it as a space.
        if let encoded = components?.percentEncodedQuery {
            components?.percentEncodedQuery = encoded.replacingOccurrences(of: "+", with: "%2B")
        }
        return components?.url
    }

    static func returnedTerm(in url: URL) -> String? {
        guard let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery else { return nil }
        for pair in query.split(separator: "&") {
            let fields = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard fields.count == 2, fields[0].removingPercentEncoding == "q" else { continue }
            return fields[1].replacingOccurrences(of: "+", with: " ").removingPercentEncoding
        }
        return nil
    }

    static func isSearchPage(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              let host = url.host?.lowercased(), ["www.xbox.com", "play.xbox.com"].contains(host) else { return false }
        var parts = url.path.split(separator: "/").map(String.init)
        if let first = parts.first,
           first.range(of: #"^[a-zA-Z]{2,3}(?:-[a-zA-Z0-9]{2,8}){1,2}$"#, options: .regularExpression) != nil {
            parts.removeFirst()
        }
        return parts == ["play", "search"] || parts == ["search"]
    }
}

/// Cached title tokens and a relevance score; never match a sequel by a
/// numeric prefix (6 must not match 60), or a description mentioning a game.
struct SearchTitleKey: Sendable {
    let game: Game
    let words: [String]
    let initials: String

    init(game: Game) {
        self.game = game
        words = SearchQuery.tokens(game.title)
        initials = String(words.compactMap { $0.first })
    }

    func score(_ query: SearchQuery) -> Int? {
        if game.matches(id: query.raw) { return 1000 }
        let wanted = query.words
        guard let first = wanted.first, !words.isEmpty else { return nil }
        if wanted == words { return 900 }
        func wordMatches(_ token: String, _ word: String) -> Bool {
            token.allSatisfy { $0.isNumber } ? token == word : word.hasPrefix(token)
        }
        if wanted.count <= words.count,
           zip(wanted, words).allSatisfy({ wordMatches($0.0, $0.1) }) { return 800 - words.count }
        if wanted.allSatisfy({ token in words.contains { wordMatches(token, $0) } }) {
            return 600 - words.count
        }
        let letters = first.allSatisfy { $0.isLetter }
        if letters, first.count >= 2, initials.hasPrefix(first),
           wanted.dropFirst().allSatisfy({ token in words.contains { wordMatches(token, $0) } }) {
            return 500 - words.count
        }
        return nil
    }

    static func ranked(_ games: [Game], for text: String, limit: Int = 100) -> [Game] {
        rankedKeys(games.map { SearchTitleKey(game: $0) }, for: SearchQuery(text), limit: limit)
    }

    static func rankedKeys(_ keys: [SearchTitleKey], for query: SearchQuery, limit: Int) -> [Game] {
        var matches: [String: (Game, Int)] = [:]
        for (index, key) in keys.enumerated() {
            if index.isMultiple(of: 128), Task.isCancelled { return [] }
            guard let score = key.score(query) else { continue }
            let id = key.game.id.uppercased()
            // A localized live title may outrank cached metadata. On equal
            // scores keep the richer catalog copy supplied first.
            if let previous = matches[id], previous.1 >= score { continue }
            matches[id] = (key.game, score)
        }
        return matches.values.sorted {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            let order = $0.0.title.localizedCaseInsensitiveCompare($1.0.title)
            if order != .orderedSame { return order == .orderedAscending }
            return $0.0.id < $1.0.id
        }.prefix(max(0, limit)).map { $0.0 }
    }
}

/// One completed play session, used for the Activity screen.
struct PlayRecord: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    let gameID: String
    let title: String
    let startedAt: Date
    var seconds: TimeInterval
    /// How the session actually ran, averaged over its samples. Zero means
    /// the session predates this or never reported statistics.
    var averageFPS: Int
    var averageLatencyMs: Int
    var averageBitrateKbps: Int

    init(id: UUID = UUID(), gameID: String, title: String,
         startedAt: Date, seconds: TimeInterval,
         averageFPS: Int = 0, averageLatencyMs: Int = 0, averageBitrateKbps: Int = 0) {
        self.id = id
        self.gameID = gameID
        self.title = title
        self.startedAt = startedAt
        self.seconds = seconds
        self.averageFPS = averageFPS
        self.averageLatencyMs = averageLatencyMs
        self.averageBitrateKbps = averageBitrateKbps
    }

    /// Decoded by hand so records written before these fields existed still
    /// load. Synthesised decoding would throw on the missing keys and take
    /// the whole activity history with it.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        gameID = try container.decode(String.self, forKey: .gameID)
        title = try container.decode(String.self, forKey: .title)
        startedAt = try container.decode(Date.self, forKey: .startedAt)
        seconds = try container.decode(TimeInterval.self, forKey: .seconds)
        averageFPS = try container.decodeIfPresent(Int.self, forKey: .averageFPS) ?? 0
        averageLatencyMs = try container.decodeIfPresent(Int.self, forKey: .averageLatencyMs) ?? 0
        averageBitrateKbps = try container.decodeIfPresent(Int.self, forKey: .averageBitrateKbps) ?? 0
    }

    var hasPerformance: Bool { averageFPS > 0 || averageLatencyMs > 0 }
}

/// A user-made collection of games.
struct GameList: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    var name: String
    var gameIDs: [String]

    init(id: UUID = UUID(), name: String, gameIDs: [String] = []) {
        self.id = id
        self.name = name
        self.gameIDs = gameIDs
    }
}
