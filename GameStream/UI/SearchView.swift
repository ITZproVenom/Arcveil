import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var catalog: Catalog
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var stream: StreamCoordinator
    @StateObject private var history = SearchHistory.shared

    @State private var query = ""
    @State private var navigationPath: [Game] = []
    @State private var handledFocusRequest = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .subheadline) private var genreTileHeight: CGFloat = 66
    @FocusState private var searchFocused: Bool
    @State private var submittedSearchURL: URL?
    @State private var submittedSearchQuery = ""
    @State private var liveGames: [Game] = []
    @State private var results: [Game] = []
    @State private var cancelledQuery: String?
    @State private var liveSearchStatus = "idle"
    @State private var liveSearchMessage = ""
    @State private var searchReloadToken = 0
    @State private var receivedLiveCards = false
    @State private var visibleLimit = 40
    /// The genre being browsed, when the player picked one from the grid.
    @State private var genreFilter: String?
    /// Game counts by genre, worked out when the catalogue changes rather
    /// than once for every genre whenever the screen is drawn.
    @State private var genreCounts: [String: Int] = [:]
    @StateObject private var navigator = RootView.Navigator.shared

    private let columns = [GridItem(.adaptive(minimum: 116, maximum: 190), spacing: 16)]

    var body: some View {
        ZStack {
            if let submittedSearchURL {
                let generation = searchReloadToken
                XboxWebView(role: .searchResults,
                            url: submittedSearchURL,
                            reloadToken: searchReloadToken,
                            onSearchResults: { url, games, status, message in
                                guard generation == searchReloadToken else { return }
                                receiveXboxResults(url, games, status, message)
                            })
                    .id(generation)
                    .frame(width: 390, height: 700)
                    .frame(width: 0, height: 0)
                    .opacity(0.001)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }

            NavigationStack(path: $navigationPath) {
                ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        searchField.id("discover-search-field")
                        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            ArcveilPageHeader(eyebrow: "XBOX CLOUD", title: "Discover",
                                              subtitle: "Find a new world to jump into.")
                                .foregroundStyle(.white)
                                .environment(\.colorScheme, .dark)
                                .padding(18)
                                .frame(minHeight: 140)
                                .background {
                                    ArcveilArt(name: "ArcveilPortal")
                                        .overlay {
                                            LinearGradient(colors: [.black.opacity(0.72), .black.opacity(0.35), .clear], startPoint: .leading, endPoint: .trailing)
                                        }
                                }
                                .clipShape(Theme.heroShape)
                                .padding(.horizontal, Theme.pageInset)
                            idleContent
                        } else {
                            liveSearchContent
                        }
                    }
                    .padding(.top, 6)
                    .padding(.bottom, 84)
                    .containerRelativeFrame(.horizontal)
                }
                .refreshable {
                    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        await catalog.refresh()
                    } else {
                        openXboxResults()
                    }
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
                .background { AuroraBackground() }
                .navigationTitle("Discover")
                .navigationBarTitleDisplayMode(.inline)

                .task(id: navigator.searchFocusRequest) {
                    let request = navigator.searchFocusRequest
                    guard request > 0, request != handledFocusRequest, navigator.tab == .search else { return }
                    navigationPath.removeAll()
                    withAnimation(.easeOut(duration: 0.18)) {
                        proxy.scrollTo("discover-search-field", anchor: .top)
                    }
                    do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
                    guard navigator.tab == .search, request == navigator.searchFocusRequest else { return }
                    handledFocusRequest = request
                    searchFocused = true
                }
                .onChange(of: navigator.tab) { _, tab in
                    if tab != .search {
                        searchFocused = false
                        cancelLiveSearch()
                    }
                }
                .onDisappear { cancelLiveSearch() }
                .onChange(of: settings.catalogRegion) { _, _ in
                    cancelLiveSearch()
                    submittedSearchQuery = ""
                    liveGames = []
                    refreshLocalResults()
                }
                .onChange(of: stream.phase.isActive) { _, active in
                    if active { cancelLiveSearch() }
                }
                .onChange(of: navigator.searchSeed, initial: true) { _, seed in
                    guard let seed else { return }
                    navigationPath.removeAll()
                    query = seed
                    navigator.searchSeed = nil
                    openXboxResults(for: seed)
                }
                .onChange(of: catalog.games, initial: true) { _, games in
                    var counts: [String: Int] = [:]
                    for game in games {
                        counts[game.genre, default: 0] += 1
                    }
                    genreCounts = counts
                }
                .onChange(of: query) { _, value in
                    let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if cancelledQuery != clean { cancelledQuery = nil }
                    if submittedSearchQuery != clean {
                        cancelLiveSearch()
                        submittedSearchQuery = ""
                        liveGames = []
                        results = []
                        liveSearchStatus = "idle"
                        liveSearchMessage = ""
                        visibleLimit = 40
                    }
                }
                .task(id: query) {
                    let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !clean.isEmpty else { return }
                    do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
                    guard !Task.isCancelled, clean == query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
                    refreshLocalResults()
                    // Search outside the cached catalog automatically only
                    // after a deliberate pause, and only while Search is visible.
                    guard clean.count >= 2,
                          DirectLaunch.productID(inLink: clean) == nil else { return }
                    do { try await Task.sleep(for: .milliseconds(780)) } catch { return }
                    guard !Task.isCancelled, navigator.tab == .search, !stream.phase.isActive,
                          clean == query.trimmingCharacters(in: .whitespacesAndNewlines),
                          cancelledQuery != clean, navigationPath.isEmpty,
                          submittedSearchQuery != clean else { return }
                    openXboxResults(for: clean, recordHistory: false)
                }
                .onChange(of: catalog.games) { _, _ in refreshLocalResults() }
                .task(id: searchReloadToken) {
                    guard submittedSearchURL != nil else { return }
                    let generation = searchReloadToken
                    do { try await Task.sleep(for: .seconds(25)) } catch { return }
                    guard generation == searchReloadToken, submittedSearchURL != nil else { return }
                    finishLiveSearch()
                }
                }
                .navigationDestination(for: Game.self) { GameDetailView(game: $0) }
            }
            .onChange(of: navigator.searchFocusRequest) { _, _ in
                if navigator.tab == .search { navigationPath.removeAll() }
            }
            .onChange(of: navigator.searchSeed) { _, seed in
                if seed != nil { navigationPath.removeAll() }
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search Xbox games", text: $query, prompt: Text("Search Xbox games").foregroundStyle(.secondary))
                .focused($searchFocused)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .onSubmit { searchFocused = false; openXboxResults() }
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
            Button {
                searchFocused = false
                openXboxResults()
            } label: {
                Image(systemName: "arrow.right").font(.headline)
                    .frame(width: 44, height: 44)
                    .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel("Search Xbox")
        }
        .padding(10)
        .modifier(CardSurfaceModifier(shape: Theme.cardShape))
        .padding(.horizontal, Theme.pageInset)
    }

    @ViewBuilder
    private var liveSearchContent: some View {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty {
            idleContent
        } else {
            VStack(alignment: .leading, spacing: 14) {
                if let direct = directTarget(for: clean),
                   !results.contains(where: { $0.matches(id: direct.id) }) {
                    directLaunchCard(direct)
                }
                if !results.isEmpty {
                    SectionHeader(title: "Results", subtitle: "\(results.count) matches")
                        .padding(.horizontal, Theme.pageInset)
                    LazyVStack(spacing: 10) {
                        ForEach(Array(results.prefix(visibleLimit))) { game in
                            ArcadeGameRow(game: game) { stream.play(game) }
                                .padding(.horizontal, Theme.pageInset)
                        }
                    }
                    if results.count > visibleLimit {
                        Button("Show more matches") { visibleLimit += 40 }
                            .padding(.horizontal, Theme.pageInset)
                    }
                }
                if DirectLaunch.productID(inLink: clean) == nil {
                    catalogSearchContent(for: clean)
                }
            }
        }
    }

    @ViewBuilder
    private func catalogSearchContent(for clean: String) -> some View {
        if submittedSearchQuery.caseInsensitiveCompare(clean) != .orderedSame {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(title: "Xbox Cloud Gaming", subtitle: "Search Xbox's live catalog")
                    .padding(.horizontal, Theme.pageInset)
                GlassCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Find current cloud-playable games directly from Xbox, including titles outside the Game Pass catalog feed.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button { openXboxResults() } label: {
                            Label("Search Xbox for ‘\(clean)’", systemImage: "magnifyingglass")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.glassProminent)
                        .buttonBorderShape(.capsule)
                    }
                }
                .padding(.horizontal, Theme.pageInset)
            }
        } else {
            switch liveSearchStatus {
            case "loading", "idle":
                LoadingNotice(title: "Asking Xbox for its live catalog…")
                Button("Cancel live search") {
                    cancelledQuery = clean
                    cancelLiveSearch()
                }
                    .font(.caption)
                    .padding(.horizontal, Theme.pageInset)
            case "results" where !liveGames.isEmpty:
                if submittedSearchURL != nil {
                    ProgressView("Checking for more matches…")
                        .font(.caption)
                        .padding(.horizontal, Theme.pageInset)
                }
            case "empty" where !matchesLocalCatalog(clean):
                EmptyNotice(systemImage: "magnifyingglass",
                            title: "No Xbox results",
                            message: liveSearchMessage.isEmpty
                                ? "Xbox Cloud Gaming returned no matches for ‘\(clean)’."
                                : liveSearchMessage,
                            actionTitle: "Search again") { openXboxResults() }
            case "empty" where matchesLocalCatalog(clean):
                EmptyView()
            case "error" where matchesLocalCatalog(clean):
                Button("Showing saved matches. Retry Xbox search") { openXboxResults() }
                    .font(.caption)
                    .padding(.horizontal, Theme.pageInset)
            default:
                ErrorNotice(title: "Xbox search unavailable",
                            message: liveSearchMessage.isEmpty
                                ? "Xbox's live results could not be read. Check your connection and try again."
                                : liveSearchMessage) {
                    openXboxResults()
                }
                .padding(.horizontal, Theme.pageInset)
            }
        }
    }

    // Submitting a catalog search must not take away the fallback action.
    private func directLaunchCard(_ direct: Game) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Start it by its product id")
                    .font(.subheadline.weight(.semibold))
                Text(catalog.games.contains { $0.matches(id: direct.id) }
                     ? "It is in the catalogue, but it can also be started directly from here."
                     : "This title is not in the app's catalogue, but it can be asked for directly. Whether the cloud streams it is Microsoft's decision.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button {
                    stream.play(direct)
                } label: {
                    Label("Play \(direct.title)", systemImage: "play.fill")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
            }
        }
        .padding(.horizontal, Theme.pageInset)
    }

    private func matchesLocalCatalog(_ clean: String) -> Bool {
        !results.isEmpty && clean == query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func refreshLocalResults() {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { results = []; return }
        let local = catalog.titleSearch(clean, limit: catalog.games.count)
        let live = submittedSearchQuery == clean ? liveGames : []
        results = live.isEmpty ? local : SearchTitleKey.ranked(local + live, for: clean, limit: local.count + live.count)
    }

    private func openXboxResults(for value: String? = nil, recordHistory: Bool = true) {
        let clean = (value ?? query).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if recordHistory { history.record(clean) }
        cancelledQuery = nil
        if DirectLaunch.productID(inLink: clean) != nil {
            cancelLiveSearch()
            return
        }
        guard navigator.tab == .search, !stream.phase.isActive else { return }
        if submittedSearchQuery == clean, submittedSearchURL != nil { return }
        guard let url = SearchQuery.url(for: clean) else {
            liveSearchStatus = "error"
            liveSearchMessage = "The search text could not be encoded."
            return
        }
        submittedSearchQuery = clean
        liveGames = []
        refreshLocalResults()
        receivedLiveCards = false
        liveSearchMessage = ""
        liveSearchStatus = "loading"
        searchReloadToken &+= 1
        submittedSearchURL = url
    }

    /// The title a query names directly, when the query is a product id or
    /// an Xbox link.
    private func directTarget(for query: String) -> Game? {
        if let link = DirectLaunch.productID(inLink: query) {
            return catalog.game(id: link.id) ?? DirectLaunch.game(forID: link.id, slug: link.slug)
        }
        if let id = DirectLaunch.productID(in: query) {
            if let known = catalog.game(id: id) { return known }
            if SearchQuery.looksLikeRawProductCode(query) { return DirectLaunch.game(forID: id) }
        }
        return nil
    }

    /// Takes the answer from the search page.
    ///
    /// The site redirects the search page to a localized path such as
    /// /en-IN/play/search, so the host and the path of the URL that comes
    /// back are not the ones that were asked for. Only the query text
    /// identifies the answer, so it is the query text that is compared.
    private func receiveXboxResults(_ sourceURL: URL, _ games: [Game],
                                   _ status: String, _ message: String) {
        // A search must be on screen for an answer to belong to it.
        guard submittedSearchURL != nil, navigator.tab == .search, !stream.phase.isActive,
              submittedSearchQuery == query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        // When the page still carries the query text, it has to be the text
        // that was searched for. The redirect can rewrite the URL and drop
        // the query it carried, and then the answer is the one the search
        // in flight is waiting for.
        guard SearchQuery.isSearchPage(sourceURL) else { return }
        if let returnedQuery = SearchQuery.returnedTerm(in: sourceURL) {
            guard returnedQuery.caseInsensitiveCompare(submittedSearchQuery) == .orderedSame else { return }
        }
        if status == "results" || status == "complete" {
            receivedLiveCards = receivedLiveCards || !games.isEmpty
            // Virtualized lists can replace an earlier page of cards. Keep
            // matching IDs already seen, and prefer richer catalog metadata.
            let search = SearchQuery(submittedSearchQuery)
            let incoming = games.map { game in
                if let cached = catalog.game(id: game.id),
                   SearchTitleKey(game: cached).score(search) != nil {
                    return cached
                }
                return game
            }
            liveGames = SearchTitleKey.ranked(incoming + liveGames, for: submittedSearchQuery, limit: incoming.count + liveGames.count)
            if !liveGames.isEmpty {
                liveSearchStatus = "results"
                refreshLocalResults()
            }
            if status == "complete" { finishLiveSearch() }
        } else {
            finishLiveSearch(explicitEmpty: status == "empty", error: message)
        }
    }

    private func cancelLiveSearch() {
        guard submittedSearchURL != nil else { return }
        searchReloadToken &+= 1
        submittedSearchURL = nil
        if liveGames.isEmpty {
            submittedSearchQuery = ""
            liveSearchStatus = "idle"
            liveSearchMessage = ""
        }
    }

    private func finishLiveSearch(explicitEmpty: Bool = false, error: String = "") {
        submittedSearchURL = nil
        if !liveGames.isEmpty {
            liveSearchStatus = "results"
        } else if explicitEmpty {
            liveSearchStatus = "empty"
            liveSearchMessage = "Xbox returned no live matches. Local catalog matches may still be available."
        } else if receivedLiveCards {
            liveSearchStatus = "error"
            liveSearchMessage = "Xbox returned unrelated cards instead of matching search results. Try again or use the local catalog."
        } else {
            liveSearchStatus = "error"
            liveSearchMessage = error.isEmpty
                ? "Xbox did not return results in time. Catalog matches are still available."
                : error
        }
        AppLog.shared.info("search", "Xbox search finished with \(liveGames.count) matches (\(liveSearchStatus))")
    }

    @ViewBuilder
    private var idleContent: some View {
        if !history.terms.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Recent searches", actionTitle: "Clear") {
                    history.clear()
                }
                .padding(.horizontal, Theme.pageInset)

                VStack(spacing: 0) {
                    ForEach(history.terms, id: \.self) { term in
                        Button {
                            // The button says "search for this again", so it
                            // searches: it only filled the field before, and
                            // the results did not appear until something
                            // else was pressed.
                            query = term
                            openXboxResults(for: term)
                        } label: {
                            HStack(spacing: 11) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .foregroundStyle(.tint)
                                    .accessibilityHidden(true)
                                Text(term).font(.subheadline)
                                Spacer(minLength: 0)
                                Image(systemName: "arrow.up.left")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .accessibilityHidden(true)
                            }
                            .padding(.vertical, 11)
                            .accessibilityLabel("Search for \(term) again")
                        }
                        .buttonStyle(.plain)
                        if term != history.terms.last { Divider().opacity(0.4) }
                    }
                }
                .padding(.horizontal, Theme.Spacing.small)
                .modifier(CardSurfaceModifier(shape: Theme.cardShape))
                .padding(.horizontal, Theme.pageInset)
            }
        }

        if let genre = genreFilter {
            let games = catalog.games(inGenre: genre)
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: genre, actionTitle: "All genres") {
                    genreFilter = nil
                }
                .padding(.horizontal, Theme.pageInset)

                if games.isEmpty {
                    EmptyNotice(systemImage: "square.stack",
                                title: "Nothing in \(genre)",
                                message: "The catalogue has no games in this genre right now.",
                                actionTitle: "All genres") { genreFilter = nil }
                        .padding(.horizontal, Theme.pageInset)
                } else {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(games) { game in
                            GameTile(game: game) { stream.play(game) }
                        }
                    }
                    .padding(.horizontal, Theme.pageInset)
                }
            }
        } else if !catalog.genres.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Browse by genre")
                    .padding(.horizontal, Theme.pageInset)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2), alignment: .leading, spacing: 12) {
                    ForEach(catalog.genres, id: \.self) { name in
                        Button {
                            // The tile says how many games are in the genre,
                            // so it shows them: it asked Xbox for a search
                            // of the genre's name before.
                            genreFilter = name
                        } label: {
                            HStack {
                                Text(name == "Multi-player Online Battle Arena" ? "MOBA" : name)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(2)
                                    .minimumScaleFactor(0.8)
                                Spacer(minLength: 0)
                                Text("\(genreCounts[name, default: 0])")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 14)
                            .frame(maxWidth: .infinity, minHeight: genreTileHeight, maxHeight: genreTileHeight, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .modifier(CardSurfaceModifier(shape: Theme.tileShape))
                        .accessibilityLabel("\(name), \(genreCounts[name, default: 0]) games")
                    }
                }
                .padding(.horizontal, Theme.pageInset)
            }
        }

        if !library.favorites.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Your favorites")
                    .padding(.horizontal, Theme.pageInset)
                GameShelf(games: Array(library.favorites.prefix(12)))
            }
        }
    }
}
