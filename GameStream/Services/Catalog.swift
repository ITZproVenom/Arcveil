import Foundation
import Combine

/// Fetches the Xbox Cloud Gaming catalog.
///
/// The list of playable IDs comes from the Game Pass "sigl" feed, and the
/// details come from Microsoft's display catalog. The detail requests run
/// concurrently rather than one page after another; 1.x fetched ten pages in
/// series with a fifteen second timeout each, which is why the first launch
/// sat on a spinner for so long.
@MainActor
final class Catalog: ObservableObject {
    static let shared = Catalog()

    @Published private(set) var games: [Game] = [] {
        didSet { rebuildSearchIndex() }
    }
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var updatedAt: Date?

    /// The Game Pass cloud list. Market and language are the device's, so a
    /// player outside the United States sees their own catalogue and their
    /// own language; a market with nothing behind it falls back to US rather
    /// than showing an empty library.
    private static let siglID = "29a81209-df6f-41fd-a528-2ae6b91f719c"
    // Public Xbox cloud galleries also used by Better xCloud.
    private static let cloudGalleryIDs = [
        siglID,
        "ce573635-7c18-4d0c-9d68-90b932393470", // All with stream-your-own-games
        "d8f4afcd-882a-49e3-86b3-f61fa0172b75", // Free-to-play
        "51f14e5d-bdcb-4e04-b9cb-76e5057702df"  // New cloud main gallery
    ]

    /// Free-to-play cloud titles are not guaranteed to appear in the Game Pass
    /// SIGL above. Keep known launchable titles searchable even when that feed
    /// omits them; merge by product ID so they never duplicate catalog entries.
    private static let additionalCloudGames = [
        Game(id: "BT5P2X999VH2", slug: "fortnite", title: "Fortnite",
             tagline: "Battle Royale", genre: "Action"),
        // Verified on the official Xbox cloud homepage on 2026-12-09.
        // Offline seed only: the live galleries and site supply other titles.
        Game(id: "9N76QGDS5GJR", slug: "where-winds-meet", title: "Where Winds Meet",
             tagline: "Open-world wuxia action RPG", genre: "RPG")
    ]

    /// Adds the titles Xbox's own cloud pages list to the catalogue.
    ///
    /// The subscription feed the app reads lags and leaves out anything
    /// outside it, so a title that launched yesterday is missing from the
    /// catalogue and cannot be started from the app at all. The site's own
    /// pages have it, and they are added as they arrive.
    /// Adds the titles Xbox's own cloud pages list and the subscription
    /// feed does not.
    ///
    /// The pages give the product id and the title, but not the genre, the
    /// description or the artwork - those come from the display catalogue,
    /// which is where every other title's details come from too. So the
    /// details are fetched for the new titles; until they arrive the title
    /// is shown with what is known, rather than being left out of the
    /// catalogue altogether.
    func addCloudSiteTitles(_ incoming: [Game]) {
        guard !incoming.isEmpty else { return }
        var known = Set(games.map { $0.id.uppercased() })
        var added: [Game] = []
        var missing: [String] = []
        for game in incoming {
            guard !known.contains(game.id.uppercased()) else { continue }
            known.insert(game.id.uppercased())
            added.append(game)
            missing.append(game.id)
        }
        guard !added.isEmpty else { return }
        games.append(contentsOf: added.sorted {
            $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        })
        log.info("catalog", "added \(added.count) titles from Xbox's own cloud list")

        // A homepage may contain hundreds of cards. Use the same bounded
        // requests as the feed and discard replies after a market switch.
        let requested = market
        let wanted = missing
        Task { [weak self] in
            guard let self else { return }
            let details = try? await self.fetchDetails(ids: wanted, market: requested.code,
                                                       language: requested.language)
            guard self.market == requested, let details, !details.games.isEmpty else { return }
            let byID = Dictionary(uniqueKeysWithValues: details.games.map { ($0.id.uppercased(), $0) })
            self.games = self.games.map { game in
                // A fresh feed response might have filled this slot already.
                guard game.genre == "Cloud", let full = byID[game.id.uppercased()] else { return game }
                return full
            }
        }
    }

    private static func includingAdditionalCloudGames(_ source: [Game]) -> [Game] {
        var result = source
        for game in additionalCloudGames where !result.contains(where: { $0.matches(id: game.id) }) {
            result.append(game)
        }
        return result
    }

    static func siglURL(market: String, language: String, galleryID: String? = nil) -> URL? {
        var components = URLComponents(string: "https://catalog.gamepass.com/sigls/v2")
        components?.queryItems = [
            URLQueryItem(name: "id", value: galleryID ?? siglID),
            URLQueryItem(name: "language", value: language),
            URLQueryItem(name: "market", value: market)
        ]
        return components?.url
    }

    private var market = CatalogMarket(AppSettings.shared.catalogRegion)
    private var feed: [Game] = []
    private static let cacheDirectory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    private var cacheURL: URL { Self.cacheDirectory.appendingPathComponent(market.cacheName) }
    private static let pageSize = 40

    private var task: Task<Void, Never>?
    /// Which refresh owns the loading flag. Two refreshes overlapping meant
    /// the cancelled one cleared the spinner belonging to the live one.
    private var loadGeneration = 0
    private let log = AppLog.shared

    private init() {
        restoreCache()
    }

    private func restoreCache() {
        feed = []
        updatedAt = nil
        let file = cacheURL
        if market.automatic, !FileManager.default.fileExists(atPath: file.path) {
            // v1 only ever used the device market. Migrate it once.
            let legacy = Self.cacheDirectory.appendingPathComponent("catalog-v1.json")
            try? FileManager.default.moveItem(at: legacy, to: file)
        }
        if let data = try? Data(contentsOf: file),
           let cached = try? JSONDecoder().decode([Game].self, from: data) {
            feed = cached
            updatedAt = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        }
        games = Self.includingAdditionalCloudGames(feed)
    }

    func selectMarket() {
        let requested = CatalogMarket(AppSettings.shared.catalogRegion)
        guard market != requested else { return }
        task?.cancel()
        task = nil
        loadGeneration &+= 1
        isLoading = false
        errorMessage = nil
        market = requested
        CloudCatalogue.shared.reset()
        restoreCache()
    }

    var genres: [String] {
        Array(Set(games.map(\.genre))).sorted()
    }

    func games(inGenre genre: String) -> [Game] {
        games.filter { $0.genre == genre }
    }

    func game(id: String) -> Game? {
        gamesByID[id.uppercased()]
    }

    func search(_ query: String) -> [Game] {
        let needle = Self.folded(query)
        guard !needle.isEmpty else { return [] }
        // Title matches first: someone typing "halo" wants the game, not every
        // shooter whose description mentions it.
        // Accents are folded on both sides, so "pokemon" finds "Pokémon".
        //
        // The folded text is prepared once when the catalog changes rather
        // than on every keystroke. Folding several hundred titles, genres and
        // descriptions for each letter typed was work repeated for no reason.
        var byTitle: [Game] = []
        var byOther: [Game] = []
        for entry in searchIndex {
            if entry.title.contains(needle) {
                byTitle.append(entry.game)
            } else if entry.other.contains(needle) {
                byOther.append(entry.game)
            }
        }
        return byTitle + byOther
    }

    private struct SearchEntry {
        let game: Game
        let title: String
        let other: String
    }

    private var searchIndex: [SearchEntry] = []
    private var titleSearchIndex: [SearchTitleKey] = []
    private var gamesByID: [String: Game] = [:]

    func titleSearch(_ query: String, limit: Int = 100) -> [Game] {
        SearchTitleKey.rankedKeys(titleSearchIndex, for: SearchQuery(query), limit: limit)
    }

    private func rebuildSearchIndex() {
        gamesByID = Dictionary(games.map { ($0.id.uppercased(), $0) }, uniquingKeysWith: { first, _ in first })
        titleSearchIndex = games.map { SearchTitleKey(game: $0) }
        searchIndex = games.map { game in
            SearchEntry(game: game,
                        title: Self.folded(game.title),
                        other: Self.folded(game.genre + " " + game.tagline))
        }
    }

    private static func folded(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
    }

    /// Awaitable so pull-to-refresh keeps its spinner until the work is done.
    func refresh() async {
        selectMarket()
        if let task { await task.value; return }
        loadGeneration &+= 1
        let generation = loadGeneration
        let task = Task { await load(generation: generation) }
        self.task = task
        await task.value
        if generation == loadGeneration { self.task = nil }
    }

    private func load(generation: Int) async {
        guard !Task.isCancelled, generation == loadGeneration else { return }
        isLoading = true
        errorMessage = nil
        defer { if generation == loadGeneration { isLoading = false } }

        do {
            let catalog = try await fetchIDs()
            log.debug("catalog", "\(catalog.ids.count) product ids for \(catalog.market)")
            let details = try await fetchDetails(ids: catalog.ids,
                                                 market: catalog.market,
                                                 language: catalog.language)
            guard !Task.isCancelled, generation == loadGeneration else { return }
            guard !details.games.isEmpty else { throw URLError(.cannotParseResponse) }

            feed = CatalogMarket.reconcile(ids: catalog.ids, fresh: details.games,
                                           cached: feed, incomplete: catalog.incomplete)
            if details.failedPages > 0 || catalog.incomplete {
                log.warn("catalog", "partial refresh, \(details.failedPages) of \(details.pageCount) detail pages incomplete")
            }
            var merged = Self.includingAdditionalCloudGames(feed)
            // What the site itself lists is added to what the subscription
            // feed lists. The feed lags and leaves out anything outside the
            // subscription, so a title that launched yesterday is missing
            // from it; the site's own pages have it.
            var seen = Set(merged.map { $0.id.uppercased() })
            var previousByID: [String: Game] = [:]
            for game in games { previousByID[game.id.uppercased()] = game }
            for (id, game) in CloudCatalogue.shared.currentTitles().sorted(by: { $0.key < $1.key }) {
                if seen.insert(id).inserted { merged.append(previousByID[id] ?? game) }
            }
            games = merged
            updatedAt = Date()
            if let data = try? JSONEncoder().encode(feed) {
                try? data.write(to: cacheURL, options: .atomic)
            }
            log.info("catalog", "loaded \(merged.count) games")
        } catch is CancellationError {
            // A refresh that was replaced by a newer one. Not a failure.
        } catch let error as URLError where error.code == .cancelled {
            // The same thing, reported by the network stack: the app asks
            // for the catalogue again as soon as it comes to the front, so
            // this happens on every launch and was being logged as a
            // warning about a failure that never happened.
            log.debug("catalog", "the refresh was replaced by a newer one")
        } catch {
            guard !Task.isCancelled, generation == loadGeneration else { return }
            // Keep whatever is already on screen; an error banner beats
            // replacing a usable catalog with nothing.
            errorMessage = error.localizedDescription
            log.warn("catalog", "refresh failed: \(error.localizedDescription)")
        }
    }

    private func fetchIDs() async throws -> (ids: [String], market: String, language: String, incomplete: Bool) {
        let currentMarket = market.code
        let currentLanguage = market.language
        var result = await Self.fetchGalleryIDs(market: currentMarket, language: currentLanguage)
        try Task.checkCancellation()
        if result.ids.isEmpty, market.automatic, currentMarket != "US" {
            log.warn("catalog", "no cloud list for \(currentMarket); using US")
            result = await Self.fetchGalleryIDs(market: "US", language: "en-us")
            try Task.checkCancellation()
            guard !result.ids.isEmpty else { throw URLError(.cannotParseResponse) }
            return (result.ids, "US", "en-us", result.incomplete)
        }
        guard !result.ids.isEmpty else { throw URLError(.cannotParseResponse) }
        return (result.ids, currentMarket, currentLanguage, result.incomplete)
    }

    // Collect each gallery independently. A failed supplemental request must
    // not empty a previously populated catalogue.
    private static func fetchGalleryIDs(market: String, language: String) async -> (ids: [String], incomplete: Bool) {
        let galleries = cloudGalleryIDs
        return await withTaskGroup(of: (Int, [String]?).self) { group in
            for (index, gallery) in galleries.enumerated() {
                group.addTask {
                    let ids = try? await Self.fetchIDs(market: market, language: language, galleryID: gallery)
                    return (index, ids)
                }
            }
            var pages: [Int: [String]] = [:]
            var incomplete = false
            for await (index, ids) in group {
                if let ids, !ids.isEmpty { pages[index] = ids } else { incomplete = true }
            }
            var seen = Set<String>()
            let ids = galleries.indices.flatMap { pages[$0] ?? [] }
                .filter { seen.insert($0.uppercased()).inserted }
            return (ids, incomplete)
        }
    }

    private static func fetchIDs(market: String, language: String, galleryID: String) async throws -> [String] {
        guard let url = siglURL(market: market, language: language, galleryID: galleryID) else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw URLError(.cannotParseResponse)
        }

        var seen = Set<String>()
        return rows.compactMap { row in
            guard let raw = row["id"] as? String,
                  let id = DirectLaunch.productID(in: raw),
                  seen.insert(id).inserted else { return nil }
            return id
        }
    }

    private func fetchDetails(ids: [String], market: String, language: String) async throws -> Details {
        let pages = stride(from: 0, to: ids.count, by: Self.pageSize).map { start in
            Array(ids[start..<min(start + Self.pageSize, ids.count)])
        }

        // Ordered results, fetched in parallel. The index keeps the catalog in
        // the order Microsoft returned it, which is roughly editorial order.
        var collected = [Int: [Game]]()
        var failedPages = 0
        try await withThrowingTaskGroup(of: (Int, [Game]?).self) { group in
            var next = 0
            // Avoid starting dozens of URLSession timeouts at once.
            for index in 0..<min(pages.count, 5) {
                group.addTask { (index, await Self.fetchPage(pages[index], market: market, language: language)) }
                next += 1
            }
            for try await (index, games) in group {
                try Task.checkCancellation()
                if let games { collected[index] = games }
                if (games?.count ?? 0) < pages[index].count { failedPages += 1 }
                if next < pages.count {
                    let index = next
                    group.addTask { (index, await Self.fetchPage(pages[index], market: market, language: language)) }
                    next += 1
                }
            }
        }

        var output: [Game] = []
        var seen = Set<String>()
        for index in pages.indices {
            for game in collected[index] ?? [] where seen.insert(game.id.uppercased()).inserted {
                output.append(game)
            }
        }
        return Details(games: output, failedPages: failedPages, pageCount: pages.count)
    }

    /// A page that could not be fetched is distinguishable from a page that
    /// genuinely held nothing. Treating the two the same is how a single
    /// failed request used to delete forty games from the catalog and report
    /// a successful refresh.
    private struct Details {
        var games: [Game]
        var failedPages: Int
        var pageCount: Int
    }

    nonisolated private static func fetchPage(_ ids: [String], market: String, language: String) async -> [Game]? {
        var components = URLComponents(string: "https://displaycatalog.mp.microsoft.com/v7.0/products")
        components?.queryItems = [
            URLQueryItem(name: "bigIds", value: ids.joined(separator: ",")),
            URLQueryItem(name: "market", value: market),
            URLQueryItem(name: "languages", value: language),
            URLQueryItem(name: "fieldsTemplate", value: "Details")
        ]
        guard let url = components?.url else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let products = json["Products"] as? [[String: Any]] else {
            return nil
        }
        let wanted = Set(ids.map { $0.uppercased() })
        return products.compactMap(game(from:)).filter { wanted.contains($0.id) }
    }

    nonisolated private static func game(from product: [String: Any]) -> Game? {
        guard let raw = product["ProductId"] as? String, let id = DirectLaunch.productID(in: raw) else { return nil }
        let localized = (product["LocalizedProperties"] as? [[String: Any]])?.first ?? [:]
        let title = ((localized["ProductTitle"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard title.count >= 2 else { return nil }

        let tagline = ((localized["ShortDescription"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let properties = product["Properties"] as? [String: Any] ?? [:]
        let rawGenre = (properties["Category"] as? String)
            ?? (properties["Categories"] as? [String])?.first
            ?? ""
        let images = localized["Images"] as? [[String: Any]] ?? []

        return Game(
            id: id,
            title: title,
            tagline: String(tagline.prefix(200)),
            genre: genre(from: rawGenre),
            posterURL: image(from: images, purposes: ["Poster", "BoxArt", "BrandedKeyArt"]),
            heroURL: image(from: images, purposes: ["SuperHeroArt", "TitledHeroArt", "FeaturePromotionalSquareArt"])
        )
    }

    nonisolated private static func image(from images: [[String: Any]], purposes: [String]) -> URL? {
        for purpose in purposes {
            if let row = images.first(where: { ($0["ImagePurpose"] as? String) == purpose }),
               let raw = row["Uri"] as? String, let url = normalised(raw) {
                return url
            }
        }
        return images.compactMap { $0["Uri"] as? String }.compactMap(normalised).first
    }

    nonisolated private static func normalised(_ raw: String) -> URL? {
        guard var parts = URLComponents(string: raw.hasPrefix("//") ? "https:" + raw : raw),
              let scheme = parts.scheme?.lowercased(), ["https", "http"].contains(scheme),
              parts.host != nil, parts.user == nil, parts.password == nil else { return nil }
        parts.scheme = "https"
        return parts.url
    }

    /// Microsoft's categories are inconsistent, so they are folded into a small
    /// set of names that are actually useful as filters.
    nonisolated private static func genre(from raw: String) -> String {
        let value = raw.lowercased()
        if value.contains("race") || value.contains("racing") || value.contains("driv") { return "Racing" }
        if value.contains("shoot") { return "Shooter" }
        if value.contains("role") || value.contains("rpg") { return "RPG" }
        if value.contains("sport") { return "Sports" }
        if value.contains("strategy") { return "Strategy" }
        if value.contains("sim") { return "Simulation" }
        if value.contains("puzzle") || value.contains("word") { return "Puzzle" }
        if value.contains("advent") { return "Adventure" }
        if value.contains("platform") { return "Platformer" }
        if value.contains("fight") { return "Fighting" }
        if value.contains("family") || value.contains("kids") { return "Family" }
        if value.contains("card") || value.contains("board") { return "Card & Board" }
        if value.contains("action") { return "Action" }
        if value.contains("horror") { return "Horror" }
        if value.contains("indie") { return "Indie" }
        return raw.isEmpty ? "Other" : raw
    }
}
