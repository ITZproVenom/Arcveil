import SwiftUI

struct SearchView: View {
    @Environment(\.menuInk) private var ink
    @Environment(\.interfaceMotion) private var motion
    @EnvironmentObject private var auth: XboxAuth
    @EnvironmentObject private var catalog: Catalog
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.gameStreamSessionActive) private var playing
    @Environment(\.reloadStyle) private var reload
    @ObservedObject private var navigator = RootView.Navigator.shared
    @FocusState private var focused: Bool
    @State private var path: [Game] = []
    @State private var handledFocus = 0
    @State private var text = ""
    @State private var options = BrowseOptions()
    @State private var browsing = false
    @State private var live = XboxSearch()
    @State private var page: Results?
    @AppStorage("discover.grid") private var grid = false

    private var term: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var active: Bool { navigator.tab == .search && path.isEmpty && !playing }
    private var idle: Bool { term.isEmpty && !browsing }
    private struct Input: Hashable {
        let term: String
        let options: BrowseOptions
        let browsing: Bool
    }
    private struct Work: Equatable {
        let input: Input
        let revision, liveRevision: Int
        let active: Bool
    }
    private struct Results {
        let input: Input
        let games: [Game]
    }
    private var input: Input { Input(term: term, options: options, browsing: browsing) }
    private var work: Work {
        Work(input: input, revision: catalog.index.revision, liveRevision: live.revision, active: active)
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                searchBar
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if idle {
                            BrowseIndex(index: catalog.index, choose: browse, repeatSearch: repeatSearch)
                            if let error = catalog.errorMessage {
                                ErrorNotice(title: "Couldn’t refresh games", message: error) {
                                    Task { await catalog.refresh() }
                                }
                            } else if catalog.isLoading && catalog.index.genres.isEmpty {
                                LoadingNotice()
                            }
                        } else {
                            matches
                        }
                    }
                    .padding(.horizontal, Theme.pageInset)
                    .padding(.top, 10).padding(.bottom, 18)
                    .frame(maxWidth: 1020).frame(maxWidth: .infinity)
                }
                .followsDockScroll()
                .id(input)
                .scrollDismissesKeyboard(.interactively)
                .refreshable {
                    if term.isEmpty { await catalog.refresh() }
                    else { submit(term) }
                }
            }
            .background { AuroraBackground() }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Game.self) { GameDetailView(game: $0) }
        }
        .background { livePage }
        .task(id: work) { await update() }
        .task(id: navigator.searchFocusRequest) { await refocus() }
        .onChange(of: navigator.searchSeed, initial: true) { _, seed in
            guard let seed else { return }
            navigator.searchSeed = nil
            repeatSearch(seed)
        }
        .onChange(of: navigator.browseSeed, initial: true) { _, seed in
            guard let seed else { return }
            navigator.browseSeed = nil
            browse(seed)
        }
        .onChange(of: term) { _, value in
            if live.term != value { live.reset() }
            if value.isEmpty && !browsing { options = BrowseOptions() }
        }
        .onChange(of: active) { _, visible in
            if !visible { focused = false; live.cancel() }
        }
        .onChange(of: settings.catalogRegion) { _, _ in
            live.reset()
            page = nil
            options = BrowseOptions()
        }
        .onDisappear { live.cancel() }
    }

    private var searchBar: some View {
        VStack(spacing: 3) {
            if idle && !focused {
                IndexHeading(title: "Discover", number: "03", subtitle: "\(catalog.games.count) cloud games")
            }
            HStack(spacing: 10) {
                if browsing {
                    Button {
                        focused = false
                        text = ""
                        options = BrowseOptions()
                        browsing = false
                    } label: {
                        Image(systemName: "chevron.left").font(.headline)
                            .frame(width: 44, height: 48)
                    }
                    .accessibilityLabel("Back to Discover")
                }
                IndexField(prompt: browsing ? "Search this selection" : "Game, Xbox link or ID",
                           text: $text, focus: $focused, submit: { submit(term) })
            }
        }
        .padding(.horizontal, Theme.pageInset).padding(.vertical, 9)
        .frame(maxWidth: 1020)
    }

    @ViewBuilder private var matches: some View {
        if let direct = directTarget {
            Text("Direct launch").font(.headline)
            DiscoveryRow(game: direct, caption: direct.id)
            if catalog.game(id: direct.id) == nil {
                Text("Xbox will check cloud availability when you launch.").font(.caption).foregroundStyle(.secondary)
            }
        } else {
            filters
            if !term.isEmpty { liveStatus }
            if options.filter == .free {
                Text("Free streams may include ads and session limits.").font(.caption).foregroundStyle(.secondary)
            }
            if let page, page.input == input {
                let games = page.games
                if games.isEmpty {
                    if live.request == nil && !catalog.isLoading {
                        Text(options.active ? "No matches with these filters." : "No saved matches.")
                            .font(.headline).padding(.vertical)
                        if options.active {
                            Button("Clear filters") { options = BrowseOptions() }
                        }
                    } else { ProgressView().frame(maxWidth: .infinity) }
                } else {
                    Text("\(games.count) \(games.count == 1 ? "game" : "games")")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                        .animation(motion.feedback, value: games.count)
                        .reloadEntry(.row)
                        .accessibilityAddTraits(.isHeader)
                    if grid {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 138, maximum: 218), spacing: 12)], spacing: 12) {
                            ForEach(games) { game in
                                GameTile(game: game) { StreamCoordinator.shared.play(game) }
                                    .contextMenu { GameCommands(game: game) }
                            }
                        }
                    } else {
                        ForEach(games) { game in
                            DiscoveryRow(game: game, caption: resultCaption(game))
                        }
                    }
                }
            } else { ProgressView().frame(maxWidth: .infinity) }
        }
    }

    private func resultCaption(_ game: Game) -> String {
        if options.order == .latest, let date = game.discovery?.releaseDay { return date + " · " + game.genre }
        if options.order == .rating, let score = game.discovery?.rating {
            return "★ " + String(format: "%.1f", score) + " · " + game.genre
        }
        return game.discoveryCaption
    }

    private var filters: some View {
        HStack(spacing: 6) {
            Menu {
                Picker("Collection", selection: $options.filter) {
                    ForEach(catalog.index.filters) { filter in Text(filter.rawValue).tag(filter) }
                }
                Menu("Genre") {
                    Picker("Genre", selection: $options.genre) {
                        Text("Every genre").tag(nil as String?)
                        ForEach(catalog.index.genres) { item in Text(item.id).tag(Optional(item.id)) }
                    }
                }
                Button("Reset filters") { options = BrowseOptions() }
            } label: {
                Label(filterTitle, systemImage: "line.3.horizontal.decrease")
                    .font(.subheadline.bold()).lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            Menu {
                Picker("Sort games", selection: $options.order) {
                    ForEach(BrowseOptions.Order.allCases, id: \.self) { sort in
                        Text(sort.rawValue).tag(sort)
                    }
                }
            } label: {
                Label(options.order == .best ? "Sort" : options.order.rawValue, systemImage: "arrow.up.arrow.down")
                    .font(.caption.bold()).frame(minWidth: 44, minHeight: 44)
            }
            Button { grid.toggle() } label: {
                Image(systemName: grid ? "list.bullet" : "square.grid.2x2.fill")
                    .reloadBounce(grid)
                    .frame(width: 44, height: 44)
            }.accessibilityLabel(grid ? "Show list" : "Show grid")
        }
        .padding(.leading, 14).padding(.trailing, 4)
        .background(reload ? ink.deep : Color.primary.opacity(0.06), in: InkCut(inset: reload ? 8 : 0))
    }

    private var filterTitle: String {
        if let genre = options.genre {
            return options.filter == .all ? genre : genre + " · " + options.filter.rawValue
        }
        return options.filter.rawValue
    }

    private var liveStatus: some View {
        HStack(spacing: 8) {
            if auth.usesNative {
                Label("Xbox cloud catalog", systemImage: "icloud")
                Spacer()
                Button("Refresh") { Task { await auth.nativeCatalog() } }
            } else if live.request != nil {
                ProgressView().controlSize(.small)
                Text("Checking Xbox…")
                Spacer()
                Button("Cancel") { live.cancel() }
            } else if !live.games.isEmpty {
                Label("Xbox results included", systemImage: "checkmark.circle")
            } else {
                Text(live.message.isEmpty ? "Local catalog" : live.message).lineLimit(2)
                Spacer(minLength: 2)
                Button(live.message.isEmpty ? "Search Xbox" : "Retry") { submit(term) }
            }
        }.font(.subheadline).frame(minHeight: 44)
    }

    @ViewBuilder private var livePage: some View {
        if !auth.usesNative, active, let request = live.request, live.term == term {
            XboxWebView(role: .searchResults, url: request.url, reloadToken: 0,
                        onSearchResults: { url, games, status, message in
                guard active, live.term == term, live.request?.id == request.id else { return }
                live.receive(id: request.id, url: url, cards: games, status: status, error: message)
            })
            .id(request.id).frame(width: 390, height: 700).frame(width: 0, height: 0)
            .opacity(0.001).allowsHitTesting(false).accessibilityHidden(true)
            .task(id: request.id) {
                do { try await Task.sleep(for: .seconds(25)) } catch { return }
                live.finish(id: request.id)
            }
        }
    }

    private var directTarget: Game? {
        if let link = DirectLaunch.productID(inLink: term) {
            return catalog.game(id: link.id) ?? DirectLaunch.game(forID: link.id, slug: link.slug)
        }
        guard let id = DirectLaunch.productID(in: term) else { return nil }
        if let known = catalog.game(id: id) { return known }
        return SearchQuery.looksLikeRawProductCode(term) ? DirectLaunch.game(forID: id) : nil
    }

    private func browse(_ selection: BrowseOptions) {
        path.removeAll()
        focused = false
        text = ""
        browsing = true
        options = selection
        live.reset()
    }

    private func repeatSearch(_ value: String) {
        path.removeAll()
        focused = false
        browsing = false
        options = BrowseOptions()
        text = value
        submit(value.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func submit(_ value: String) {
        guard !value.isEmpty, navigator.tab == .search, !playing else { return }
        SearchHistory.shared.record(value)
        guard directTarget == nil else { live.reset(); return }
        if !auth.usesNative { live.start(value) }
    }

    private func refocus() async {
        let request = navigator.searchFocusRequest
        guard request > 0, handledFocus != request, navigator.tab == .search else { return }
        let returning = !path.isEmpty
        path.removeAll()
        if returning {
            do { try await Task.sleep(for: .milliseconds(320)) } catch { return }
        }
        guard active, request == navigator.searchFocusRequest else { return }
        handledFocus = request
        focused = true
    }

    private func update() async {
        let job = work
        guard active else { return }
        guard !idle, directTarget == nil else { page = nil; return }
        let key = job.input
        let snapshot = catalog.index
        let extra = live.term == key.term ? live.games : []
        if !key.term.isEmpty && page?.input.term != key.term {
            do { try await Task.sleep(for: .milliseconds(95)) } catch { return }
        }
        let search = Task.detached(priority: .userInitiated) {
            snapshot.results(term: key.term, options: key.options, extra: extra)
        }
        let games = await withTaskCancellationHandler { await search.value } onCancel: { search.cancel() }
        guard !Task.isCancelled, work == job else { return }
        page = Results(input: key, games: games)
        // Explicit submit always reaches Xbox. Avoid spinning up a WebView
        // for an exact local title or for a user browsing a filtered list.
        guard !auth.usesNative, key.term.count >= 2, live.term != key.term, !browsing,
              games.first?.title.caseInsensitiveCompare(key.term) != .orderedSame else { return }
        do { try await Task.sleep(for: .milliseconds(805)) } catch { return }
        guard !Task.isCancelled, work == job, live.term != key.term, active else { return }
        live.start(key.term)
    }
}

private struct BrowseIndex: View {
    @Environment(\.menuInk) private var ink
    let index: DiscoveryIndex
    let choose: (BrowseOptions) -> Void
    let repeatSearch: (String) -> Void
    @ObservedObject private var history = SearchHistory.shared
    @Environment(\.reloadStyle) private var reload
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        if !history.terms.isEmpty {
            HStack {
                Text("Recent searches").font(.headline)
                Spacer()
                Button("Clear") { history.clear() }.font(.subheadline).frame(minHeight: 44)
            }
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(history.terms, id: \.self) { term in
                        Button { repeatSearch(term) } label: {
                            Label(term, systemImage: "clock.arrow.circlepath")
                                .lineLimit(1).frame(maxWidth: 220, minHeight: 44).padding(.horizontal, 12)
                                .background(Color.primary.opacity(0.1), in: Capsule())
                        }.buttonStyle(ReloadPress()).reloadEntry(.row)
                    }
                }
            }.scrollIndicators(.hidden)
        }
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(index.filters) { option in
                    Button { choose(BrowseOptions(filter: option)) } label: {
                        Text(reload ? option.rawValue.uppercased() : option.rawValue)
                            .font(reload && !size.isAccessibilitySize ? ink.type(22) : .headline)
                            .foregroundStyle(reload ? (ink.phantom && option != .all ? Color.white : .black) : .primary)
                            .padding(.horizontal, 16).frame(minHeight: 48)
                            .background(reload ? (option == .all ? Color.white : ink.edge) : Color.primary.opacity(0.1),
                                        in: InkCut(inset: ink.alternate ? 0 : 8))
                    }.buttonStyle(ReloadPress()).reloadEntry(.row, index: 1)
                }
            }
        }.scrollIndicators(.hidden)
        if !index.genres.isEmpty {
            if reload { ReloadHeading(text: "Genres", size: 32).reloadEntry(.heading) }
            else { Text("Genres").font(.title2.bold()) }
            LazyVGrid(columns: ink.terminal ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: size.isAccessibilitySize ? 248 : 134), spacing: 12)], spacing: 12) {
                ForEach(Array(index.genres.enumerated()), id: \.element.id) { position, genre in
                    Button { choose(BrowseOptions(genre: genre.id)) } label: {
                        if ink.terminal {
                            HStack {
                                Text(genre.id).multilineTextAlignment(.leading)
                                Spacer()
                                Text("[ \(genre.count) ]")
                            }.font(.body.monospaced()).padding().foregroundStyle(ink.deep).background(ink.paper)
                        } else {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(genre.count)").font(.caption.bold().monospacedDigit())
                                .foregroundStyle(.black).padding(.horizontal, 9).padding(.vertical, 2)
                                .background(.white, in: InkCut(inset: 4))
                            Spacer(minLength: 12)
                            Text(reload ? genre.id.uppercased() : genre.id)
                                .font(reload && !size.isAccessibilitySize ? ink.type(24) : .headline)
                                .multilineTextAlignment(.leading).foregroundStyle(.white)
                        }
                        .padding(12).frame(maxWidth: .infinity, minHeight: 106, alignment: .leading)
                        .background {
                            GameArtwork(url: genre.artwork, cornerRadius: 0, thumbnail: true)
                                .overlay(LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.93)],
                                                        startPoint: .top, endPoint: .bottom))
                        }
                        .clipShape(RoundedRectangle(cornerRadius: reload ? 2 : 14))
                        .overlay(alignment: .bottom) {
                            if reload { Rectangle().fill(ink.edge).frame(height: 2) }
                        }
                        }
                    }.buttonStyle(ReloadPress())
                        .overlay { if ink.alternate { LiveMenuArt(surface: .panel) } }
                        .reloadEntry(.tile, index: min(3, position)).panelTravel()
                        .accessibilityLabel("\(genre.id), \(genre.count) games")
                }
            }
        }
    }
}
