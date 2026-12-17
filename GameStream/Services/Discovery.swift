import Foundation

/// Only report capabilities actually returned by the display catalog. An
/// appearance in a gallery is not proof of an individual account's rights.
extension Game.Discovery {
    init(product: [String: Any], genres: [String]) {
        self.init()
        let properties = product["Properties"] as? [String: Any] ?? [:]
        let market = (product["MarketProperties"] as? [[String: Any]])?.first
        group = (properties["ProductGroupId"] as? String)?.lowercased()
        categories = genres
        let attributes = properties["Attributes"] as? [[String: Any]] ?? []
        let supported = ["XblOnlineCoop", "XblOnlineMultiPlayer", "SinglePlayer"]
        modes = attributes.compactMap { $0["Name"] as? String }.filter(supported.contains)
        if let raw = market?["OriginalReleaseDate"] as? String {
            let date = String(raw.prefix(10))
            if date.count == 10, date > "1970-01-01", date.filter(\.isNumber).count == 8 {
                releaseDay = date
            }
        }
        let usage = market?["UsageData"] as? [[String: Any]]
        if let all = usage?.first(where: { $0["AggregateTimeSpan"] as? String == "AllTime" }),
           let value = all["AverageRating"] as? Double, (0...5).contains(value) {
            rating = value
            votes = all["RatingCount"] as? Int ?? 0
        }
    }
}

enum GameFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All games"
    case pass = "Game Pass"
    case free = "Free streams"
    case coop = "Online co-op"
    case multiplayer = "Online multiplayer"
    case solo = "Single player"
    case rated = "Highly rated"

    var id: String { rawValue }
    func accepts(_ game: Game) -> Bool {
        let info = game.discovery
        switch self {
        case .all: return true
        case .pass: return info?.pass == true
        case .free: return info?.free == true
        case .coop: return info?.modes.contains("XblOnlineCoop") == true
        case .multiplayer: return info?.modes.contains("XblOnlineMultiPlayer") == true
        case .solo: return info?.modes.contains("SinglePlayer") == true
        case .rated: return (info?.rating ?? 0) >= 4.2 && (info?.votes ?? 0) >= 100
        }
    }
}

struct BrowseOptions: Hashable, Sendable {
    enum Order: String, CaseIterable, Sendable {
        case best = "Default"
        case title = "A–Z"
        case latest = "Release date"
        case rating = "Rating"
    }

    var genre: String?
    var filter = GameFilter.all
    var order = Order.best
    var active: Bool { genre != nil || filter != .all || order != .best }
    func accepts(_ game: Game) -> Bool {
        guard filter.accepts(game) else { return false }
        guard let genre else { return true }
        return game.genre == genre || game.discovery?.categories.contains(genre) == true
    }

    func sorted(_ games: [Game]) -> [Game] {
        switch order {
        case .best: return games
        case .title: return games.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .latest: return games.sorted { ($0.discovery?.releaseDay ?? "") > ($1.discovery?.releaseDay ?? "") }
        case .rating: return games.sorted { ($0.discovery?.rating ?? -1) > ($1.discovery?.rating ?? -1) }
        }
    }
}

/// One immutable snapshot per catalog revision. Its normalized titles are
/// shared across queries, including while Xbox is sending additional cards.
struct DiscoveryIndex: Sendable {
    struct Genre: Identifiable, Sendable {
        var id: String
        var count: Int
        var artwork: URL?
    }

    let revision: Int
    private let browseGames: [Game]
    let keys: [SearchTitleKey]
    let genres: [Genre]
    let filters: [GameFilter]
    fileprivate let identities: [String: String]
    var count: Int { keys.count }

    init(games: [Game] = [], revision: Int = 0) {
        self.revision = revision
        var entries = [SearchTitleKey]()
        var names = [String: String]()
        var groups = [String: Genre]()
        var available = Set<GameFilter>()
        var usedArtwork = Set<URL>()
        entries.reserveCapacity(games.count)
        for game in games {
            if Task.isCancelled { break }
            let id = game.id.uppercased()
            guard names[id] == nil else { continue }
            let key = SearchTitleKey(game: game)
            entries.append(key)
            names[id] = Self.identity(key)
            for filter in GameFilter.allCases where !available.contains(filter) && filter.accepts(game) {
                available.insert(filter)
            }
            let categories = Set([game.genre] + (game.discovery?.categories ?? []))
            for genre in categories.sorted() where !genre.isEmpty && genre != "Cloud" && genre != "Other" {
                var item = groups[genre] ?? Genre(id: genre, count: 0)
                item.count += 1
                if item.artwork == nil, let art = game.heroURL ?? game.posterURL,
                   usedArtwork.insert(art).inserted { item.artwork = art }
                groups[genre] = item
            }
        }
        // Break up alphabetical runs and clusters of editions. Browsing
        // retains every product; specific releases remain searchable by ID.
        var generator = Rotation(state: UInt64(Date().timeIntervalSince1970 / 86400))
        var main = [Game](), other = [Game]()
        var titles = Set<String>(), families = Set<String>()
        for key in entries {
            let game = key.game
            let title = names[game.id.uppercased()] ?? game.title
            let family = game.discovery?.group ?? ""
            if titles.contains(title) || (!family.isEmpty && families.contains(family)) {
                other.append(game)
            } else {
                titles.insert(title)
                families.insert(family)
                main.append(game)
            }
        }
        main.shuffle(using: &generator)
        other.shuffle(using: &generator)
        browseGames = main + other
        keys = entries
        identities = names
        genres = groups.values.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
        filters = GameFilter.allCases.filter { $0 == .all || available.contains($0) }
    }

    func results(term: String, options: BrowseOptions, extra: [Game] = []) -> [Game] {
        let query = SearchQuery(term)
        if query.raw.isEmpty {
            if !options.active { return browseGames }
            return options.sorted(browseGames.filter(options.accepts))
        }
        // Rank directly from prepared tokens. The matcher resolves duplicate
        // IDs across localized live results and the saved catalog.
        let candidates = extra.isEmpty ? keys : keys + extra.map { SearchTitleKey(game: $0) }
        let ranked = SearchTitleKey.rankedKeys(candidates, for: query, limit: candidates.count)
        return options.sorted(options.active ? ranked.filter(options.accepts) : ranked)
    }

    func related(to game: Game, limit: Int = 12) -> [Game] {
        guard count > 1, limit > 0 else { return [] }
        let genre = game.genre
        var names = Set([identities[game.id.uppercased()] ?? Self.identity(SearchTitleKey(game: game))])
        var families = Set([game.discovery?.group ?? ""])
        let hash = game.id.uppercased().utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
        var start = Rotation(state: hash)
        let offset = Int(start.next() % UInt64(count))
        var output = [Game]()
        for i in 0..<count {
            let candidate = browseGames[(i + offset) % count]
            guard candidate.genre == genre || candidate.discovery?.categories.contains(genre) == true,
                  !candidate.matches(id: game.id), let title = identities[candidate.id.uppercased()],
                  !names.contains(title) else { continue }
            let family = candidate.discovery?.group ?? ""
            guard family.isEmpty || families.insert(family).inserted else { continue }
            names.insert(title)
            output.append(candidate)
            if output.count == limit { break }
        }
        return output
    }

    // Collapse editions on Home only. A direct search or library lookup
    // must still be able to open any individual SKU, including sequels.
    fileprivate static func identity(_ key: SearchTitleKey) -> String {
        var words = key.words
        while let last = words.last, words.count > 1 {
            if ["edition", "standard", "deluxe", "ultimate", "premium", "definitive", "bundle",
                "remastered", "complete", "enhanced", "digital", "collection"].contains(last) {
                words.removeLast()
            } else if let platform = words.lastIndex(of: "xbox"), platform > 0,
                      words[platform...].allSatisfy({ ["xbox","one","series","x","10","s","and","for"].contains($0) }) {
                words.removeSubrange(platform...)
                if words.last == "for" { words.removeLast() }
            } else { break }
        }
        return words.isEmpty ? key.game.id.uppercased() : words.joined(separator: " ")
    }
}

struct HomeSelections: Sendable {
    var queue: [Game] = []
    var recents: [Game] = []
    var pins: [Game] = []
    var favorites: [Game] = []
    var played: Set<String> = []
}

struct HomeFeed: Sendable {
    struct Shelf: Identifiable, Sendable {
        let id: String
        let title: String
        let caption: String
        let games: [Game]
    }
    var lead: Game?
    var leadLabel = "Spotlight"
    var saved: [Game] = []
    var shelves: [Shelf] = []
    var suggestedIDs: Set<String> = []
}

/// Deterministic per day and shuffle, independent of Swift's per-process Hasher.
private struct Rotation: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }
}

extension DiscoveryIndex {
    func home(_ selections: HomeSelections, day: String, shuffle: Int,
              previous: Set<String> = []) -> HomeFeed {
        var feed = HomeFeed()
        var rotation = Rotation(state: UInt64(day.filter(\.isNumber)) ?? 0)
        rotation.state &+= UInt64(truncatingIfNeeded: shuffle) &* 7919
        var used = Set<String>()
        var groups = Set<String>()
        var ids = Set<String>()
        func claim(_ game: Game) -> Bool {
            let id = game.id.uppercased()
            let title = identities[id] ?? Self.identity(SearchTitleKey(game: game))
            let group = game.discovery?.group ?? ""
            guard !ids.contains(id), !used.contains(title), group.isEmpty || !groups.contains(group) else { return false }
            ids.insert(id)
            used.insert(title)
            if !group.isEmpty { groups.insert(group) }
            return true
        }

        // A saved game appears once even when it is pinned, queued and recent.
        let personal = selections.queue + selections.recents + selections.pins + selections.favorites
        feed.lead = selections.queue.first ?? selections.recents.first ?? selections.pins.first
        if let lead = feed.lead {
            _ = claim(lead)
            feed.leadLabel = !selections.queue.isEmpty ? "Up next" : !selections.recents.isEmpty ? "Resume" : "Pinned"
        }
        for game in selections.pins + selections.queue + selections.recents + selections.favorites {
            if claim(game) { feed.saved.append(game) }
        }
        let preferred = Set(personal.map(\.genre)).subtracting(["", "Other", "Cloud"])
        var pool = keys.compactMap { key -> Game? in
            let game = key.game
            if selections.played.contains(game.id.uppercased()) {
                _ = claim(game)
                return nil
            }
            guard (game.discovery?.releaseDay ?? "") <= day else { return nil }
            return game
        }
        pool.shuffle(using: &rotation)
        if Task.isCancelled { return feed }
        // Reserve the previous rotation before filling any specific shelf.
        // Otherwise a narrow filter can keep recycling its few eligible hits
        // even when the catalog has plenty of unexplored games.
        if !previous.isEmpty {
            let old = pool.filter { previous.contains($0.id.uppercased()) }
            let oldNames = Set(old.compactMap { identities[$0.id.uppercased()] })
            let oldGroups = Set(old.compactMap { $0.discovery?.group }.filter { !$0.isEmpty })
            let fresh = pool.filter {
                let id = $0.id.uppercased()
                let name = identities[id] ?? ""
                let group = $0.discovery?.group ?? ""
                return !ids.contains(id) && !used.contains(name) && !oldNames.contains(name)
                    && !oldGroups.contains(group) && !groups.contains(group)
            }
            if fresh.count >= min(20, max(2, pool.count / 3)) { pool = fresh }
        }
        // Show artwork and the two playable galleries first. Keep a full
        // fallback pool for sparse markets and legacy offline caches.
        var buckets = Array(repeating: [Game](), count: 6)
        for game in pool {
            let fallback = previous.contains(game.id.uppercased()) ? 3 : 0
            let priority = game.posterURL == nil && game.heroURL == nil ? 2 :
                (game.discovery?.pass == true || game.discovery?.free == true ? 0 : 1)
            buckets[fallback + priority].append(game)
        }
        pool = buckets.flatMap { $0 }
        func pick(_ candidates: [Game], limit: Int, diverse: Bool = false) -> [Game] {
            var result = [Game]()
            var counts = [String: Int]()
            for pass in 0...(diverse ? 1 : 0) {
                for game in candidates {
                    if result.count == limit || Task.isCancelled { return result }
                    if diverse && pass == 0 && counts[game.genre, default: 0] >= 2 { continue }
                    if claim(game) {
                        result.append(game)
                        counts[game.genre, default: 0] += 1
                        feed.suggestedIDs.insert(game.id.uppercased())
                    }
                }
            }
            return result
        }
        if feed.lead == nil {
            feed.lead = pick(pool, limit: 1).first ?? feed.saved.first
            if feed.lead == nil { feed.lead = keys.first?.game }
            if let lead = feed.lead { feed.saved.removeAll { $0.matches(id: lead.id) } }
        }
        func add(_ id: String, _ title: String, _ caption: String, _ candidates: [Game], diverse: Bool = true) {
            guard !Task.isCancelled else { return }
            let picked = pick(candidates, limit: min(10, max(3, pool.count / 7)), diverse: diverse)
            if !picked.isEmpty {
                feed.shelves.append(.init(id: id, title: title, caption: caption, games: picked))
            }
        }
        if !preferred.isEmpty {
            add("taste", "For you", "From genres you play", pool.filter { preferred.contains($0.genre) })
        }
        let releases = pool.filter { $0.discovery?.releaseDay != nil && !ids.contains($0.id.uppercased()) }
        if !releases.isEmpty {
            let latest = BrowseOptions(order: .latest).sorted(releases)
            let window = latest.prefix(40).shuffled(using: &rotation)
            let fresh = window.filter { !previous.contains($0.id.uppercased()) }
            let picks = BrowseOptions(order: .latest).sorted(Array(fresh.prefix(10)))
            add("recent", "Recent releases", "By Xbox release date", picks + window, diverse: false)
        }
        add("free", "Free streams", "Ads and session limits may apply", pool.filter(GameFilter.free.accepts))
        add("coop", "Team up", "Online co-op", pool.filter(GameFilter.coop.accepts))
        add("rated", "Highly rated", "4.2+ stars from at least 100 ratings", pool.filter(GameFilter.rated.accepts))
        let themed = genres.filter { $0.count >= 4 }.shuffled(using: &rotation)
        for genre in themed.prefix(2) {
            add("genre-" + genre.id, genre.id, "Explore the genre",
                pool.filter(BrowseOptions(genre: genre.id).accepts), diverse: false)
        }
        add("mix", "Wild cards", "A mix from across the catalog", pool)
        return feed
    }
}
