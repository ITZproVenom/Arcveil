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

    /// Match title tokens, compact abbreviations and sequel numbers without
    /// treating unrelated recommendation cards as search results.
    func matchesSearch(_ query: String) -> Bool {
        if matches(id: query.trimmingCharacters(in: .whitespacesAndNewlines)) { return true }
        func tokens(_ value: String) -> [String] {
            let romans = ["ii": "2", "iii": "3", "iv": "4", "v": "5", "vi": "6",
                          "vii": "7", "viii": "8", "ix": "9", "x": "10"]
            let folded = value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).lowercased()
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
            return words.map { romans[$0] ?? $0 }
        }
        let wanted = tokens(query)
        let title = tokens(self.title)
        guard let first = wanted.first, !title.isEmpty else { return false }
        func contains(_ token: String) -> Bool {
            title.contains { word in token.allSatisfy { $0.isNumber } ? word == token : word.hasPrefix(token) }
        }
        if wanted.allSatisfy({ contains($0) }) { return true }
        let initials = String(title.compactMap { $0.first })
        return first.count >= 2 && initials.hasPrefix(first) && wanted.dropFirst().allSatisfy { contains($0) }
    }

    func matches(id other: String) -> Bool {
        id.caseInsensitiveCompare(other) == .orderedSame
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
