import SwiftUI

struct LibraryView: View {
    @Environment(\.menuInk) private var ink
    @Environment(\.reloadStyle) private var reload
    enum Shelf: String, CaseIterable, Identifiable {
        case allGames, favorites, recents, queue, lists

        var id: String { rawValue }

        var title: String {
            switch self {
            case .favorites: return "Favorites"
            case .recents: return "Recent"
            case .queue: return "Up next"
            case .lists: return "Lists"
            case .allGames: return "All games"
            }
        }

        var icon: String {
            switch self {
            case .favorites: return "heart.fill"
            case .recents: return "clock.fill"
            case .queue: return "text.line.first.and.arrowtriangle.forward"
            case .lists: return "folder.fill"
            case .allGames: return "square.grid.2x2.fill"
            }
        }
    }

    enum Sort: String, CaseIterable, Identifiable, Sendable {
        case custom, title, playtime

        var id: String { rawValue }

        var title: String {
            switch self {
            case .custom: return "Default order"
            case .title: return "Title"
            case .playtime: return "Most played"
            }
        }
    }

    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var catalog: Catalog
    @EnvironmentObject private var stream: StreamCoordinator

    @SceneStorage("GameStream.Library.shelf") private var shelfSelection = ""
    private var shelf: Shelf {
        get { Shelf(rawValue: shelfSelection) ?? .favorites }
        nonmutating set { shelfSelection = newValue.rawValue }
    }
    @State private var sort: Sort = .custom
    @State private var collectionQuery = ""
    @AppStorage("arcveil.library.grid") private var artworkGrid = false
    @State private var genre: String?
    @State private var newListName = ""
    @State private var showingNewList = false
    /// The filtered and sorted games, worked out when something changes
    /// rather than on every redraw.
    @State private var visibleGames: [Game] = []
    @State private var genres: [String] = []

    @State private var collectionOverview = true
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if collectionOverview {
                        ArcveilPageHeader(eyebrow: "COLLECTION", title: "Game vault",
                                          subtitle: "Every game, every collection, in one place.")
                            .padding(.horizontal, Theme.pageInset)
                        collectionIndex
                    } else {
                        Button {
                            collectionOverview = true
                        } label: {
                            Label("All collections", systemImage: "chevron.left")
                                .font(.subheadline.weight(.semibold))
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.tint)
                        .padding(.horizontal, Theme.pageInset)
                        ArcveilPageHeader(eyebrow: "GAME VAULT", title: shelf.title,
                                          subtitle: shelf == .lists ? "Your curated collections" : "\(games.count) games")
                            .padding(.horizontal, Theme.pageInset)
                        if shelf == .lists {
                            ListsSection(showingNewList: $showingNewList)
                        } else {
                            collectionTools
                            if !genres.isEmpty { genreFilter }
                            gamesGrid
                        }
                    }
                }
                .padding(.top, 6)
                .padding(.bottom, 36)
                // The page is exactly as wide as the screen, whatever a
                // child would prefer. Without this one greedy row drags
                // every other row off the right edge with it.
                .containerRelativeFrame(.horizontal)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            .followsDockScroll()
            .background { AuroraBackground() }
            // Unfavouriting the last racing game used to leave "Racing"
            // selected and invisible, so the shelf looked empty and said
            // there were no favourites at all.
            .onChange(of: collectionOverview) { _, _ in MenuAudio.shared.play(.panel, ink.theme) }
            .onChange(of: genres) { _, names in
                if let genre, !names.contains(genre) { self.genre = nil }
            }
            // The library opened on Favourites, which is empty for almost
            // everyone: the first thing on the screen was an empty state
            // with nothing else on it. It now opens on the first shelf that
            // has something in it.
            .onAppear {
                // Choose a default only once. Returning to Library should
                // never switch away from a shelf the player already picked.
                guard Shelf(rawValue: shelfSelection) == nil else { return }
                shelf = !library.favorites.isEmpty ? .favorites
                    : (library.recents.isEmpty ? .allGames : .recents)
            }
            .task(id: refreshKey) { await refresh() }
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if shelf == .lists && !collectionOverview {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showingNewList = true
                        } label: {
                            Image(systemName: "folder.badge.plus")
                        }
                        .accessibilityLabel("New list")
                    }
                } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Picker("Sort", selection: $sort) {
                                ForEach(Sort.allCases) { option in
                                    Text(option.title).tag(option)
                                }
                            }
                        } label: {
                            Image(systemName: "arrow.up.arrow.down")
                        }
                        .accessibilityLabel("Sort")
                    }
                }
            }
            .navigationDestination(for: Game.self) { GameDetailView(game: $0) }
            .navigationDestination(for: GameList.self) { ListDetailView(list: $0) }
            .alert("New list", isPresented: $showingNewList) {
                TextField("Name", text: $newListName)
                Button("Create") {
                    library.createList(named: newListName)
                    newListName = ""
                }
                .disabled(newListName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel", role: .cancel) { newListName = "" }
            } message: {
                Text("Group games however you like — a backlog, co-op night, anything.")
            }
        }
    }

    // MARK: - Pieces

    private var collectionIndex: some View {
        VStack(spacing: 12) {
            collectionTile(.allGames, featured: true)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12),
                                     count: ink.terminal || dynamicTypeSize.isAccessibilitySize ? 1 : 2), spacing: 12) {
                ForEach(Shelf.allCases.filter { $0 != .allGames }) { item in
                    collectionTile(item)
                }
            }
        }
        .padding(.horizontal, Theme.pageInset)
    }

    private func collectionTile(_ item: Shelf, featured: Bool = false) -> some View {
        Button {
            shelf = item
            genre = nil
            collectionQuery = ""
            sort = .custom
            collectionOverview = false
        } label: {
            Group {
                if ink.terminal {
                    HStack {
                        Image(systemName: item.icon)
                        Text(item.title.uppercased()).font(.body.monospaced())
                        Spacer()
                        Image(systemName: "chevron.right")
                    }.padding().foregroundStyle(ink.deep).background(ink.paper)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Image(systemName: item.icon).font(.title3.weight(.semibold))
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.right").font(.caption.weight(.bold))
                        }
                        .foregroundStyle(.white.opacity(0.9))
                        Spacer(minLength: 8)
                        Text(reload ? item.title.uppercased() : item.title)
                            .font(reload ? ink.type(featured ? 34 : 26) : (featured ? .title2.weight(.heavy) : .headline.weight(.bold)))
                            .foregroundStyle(.white)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(collectionCount(item))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.8))
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, minHeight: featured ? 152 : 128, alignment: .leading)
                    .background { ArcveilArt(name: collectionArt(item)) }
                    .clipShape(RoundedRectangle(cornerRadius: reload ? 2 : Theme.cardRadius))
                    .border(ink.comic ? Color.white : .clear, width: 3)
                    .rotationEffect(.degrees(ink.comic ? (featured ? -1 : 2) : 0))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ReloadPress())
        .overlay { if ink.alternate { LiveMenuArt(surface: .panel) } }
        .reloadEntry(.tile, index: Shelf.allCases.firstIndex(of: item) ?? 0).panelTravel()
        .accessibilityLabel(item.title)
        .accessibilityValue(collectionCount(item))
    }

    private func collectionArt(_ item: Shelf) -> String {
        switch item {
        case .allGames: return "ArcveilCollection"
        case .favorites: return "ArcveilFavorites"
        case .recents: return "ArcveilHistory"
        case .queue: return "ArcveilQueue"
        case .lists: return "ArcveilLists"
        }
    }

    private func collectionCount(_ item: Shelf) -> String {
        switch item {
        case .allGames: return "\(catalog.games.count) games"
        case .favorites: return "\(library.favorites.count) saved"
        case .recents: return "\(library.recents.count) played"
        case .queue: return "\(library.queue.count) queued"
        case .lists: return "\(library.lists.count) lists"
        }
    }

    private var collectionTools: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                .reloadBounce(collectionQuery.isEmpty)
            TextField("Filter this collection", text: $collectionQuery)
                .autocorrectionDisabled()
            if !collectionQuery.isEmpty {
                Button { collectionQuery = "" } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear collection filter")
            }
            if shelf != .queue {
                Button { artworkGrid.toggle() } label: {
                    Image(systemName: artworkGrid ? "list.bullet" : "square.grid.2x2")
                        .reloadBounce(artworkGrid)
                        .frame(width: 44, height: 44)
                        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(artworkGrid ? "Switch to list" : "Switch to artwork grid")
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.06), in: Theme.cardShape)
        .padding(.horizontal, Theme.pageInset)
    }

    private var genreFilter: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 9) {
                    FilterChip(title: "All genres", isSelected: genre == nil) {
                        withAnimation(.smooth) { genre = nil }
                    }
                    .id("all")
                    ForEach(availableGenres, id: \.self) { name in
                        FilterChip(title: name, isSelected: genre == name) {
                            withAnimation(.smooth) { genre = (genre == name) ? nil : name }
                        }
                        .id(name)
                    }
                }
                .padding(.horizontal, Theme.pageInset)
            }
            .scrollIndicators(.visible)
            .onAppear {
                proxy.scrollTo(genre ?? "all", anchor: .center)
            }
            .onChange(of: genre) { _, value in
                withAnimation(.smooth) { proxy.scrollTo(value ?? "all", anchor: .center) }
            }
        }
    }

    @ViewBuilder
    private var gamesGrid: some View {
        if games.isEmpty {
            if !collectionQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                EmptyNotice(systemImage: "magnifyingglass", title: "No matching games",
                            message: "Try another title or clear the filter.",
                            actionTitle: "Clear filter") { collectionQuery = "" }
                    .padding(.horizontal, Theme.pageInset)
            } else if shelf == .allGames, catalog.isLoading {
                LoadingNotice()
            } else if shelf == .allGames, let error = catalog.errorMessage {
                ErrorNotice(title: "Catalog unavailable", message: error) {
                    Task { await catalog.refresh() }
                }
                .padding(.horizontal, Theme.pageInset)
            } else {
                emptyState
            }
        } else if artworkGrid && shelf != .queue {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 220), spacing: 12)], spacing: 16) {
                ForEach(games) { game in
                    GameTile(game: game) { stream.play(game) }
                        .contextMenu { menu(for: game) }
                }
            }
            .padding(.horizontal, Theme.pageInset)
        } else {
            LazyVStack(spacing: 10) {
                if shelf == .queue {
                    Text(queueDetail)
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("Hold a game to reorder the actual play queue.")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(games) { game in
                    ArcadeGameRow(game: game, detail: queuePosition(game)) { stream.play(game) }
                        .contextMenu { menu(for: game) }
                }
            }
            .padding(.horizontal, Theme.pageInset)
        }
    }

    private func queuePosition(_ game: Game) -> String? {
        guard shelf == .queue, let position = library.queue.firstIndex(where: { $0.matches(id: game.id) }) else { return nil }
        return "#\(position + 1) · \(game.genre)"
    }

    @ViewBuilder
    private func menu(for game: Game) -> some View {
        Button {
            stream.play(game)
        } label: {
            Label("Play", systemImage: "play.fill")
        }
        Button {
            library.toggleFavorite(game)
        } label: {
            Label(library.isFavorite(game) ? "Remove favorite" : "Add favorite",
                  systemImage: library.isFavorite(game) ? "heart.slash" : "heart")
        }
        Button {
            library.toggleQueue(game)
        } label: {
            Label(library.isQueued(game) ? "Remove from Up next" : "Add to Up next",
                  systemImage: library.isQueued(game) ? "minus.circle" : "text.badge.plus")
        }
        Button { library.togglePin(game) } label: {
            Label(library.isPinned(game) ? "Unpin" : "Pin to quick launch", systemImage: "pin")
        }
        if shelf == .queue, let index = library.queue.firstIndex(where: { $0.matches(id: game.id) }) {
            if index > 0 {
                Button { library.moveQueueToFront(game) } label: {
                    Label("Move to front", systemImage: "arrow.up.to.line")
                }
                Button { library.moveQueue(game, by: -1) } label: {
                    Label("Move up", systemImage: "arrow.up")
                }
            }
            if index + 1 < library.queue.count {
                Button { library.moveQueue(game, by: 1) } label: {
                    Label("Move down", systemImage: "arrow.down")
                }
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        switch shelf {
        case .favorites:
            EmptyNotice(systemImage: "heart",
                        title: "No favorites yet",
                        message: "Tap the heart on any game and it will wait for you here.")
        case .recents:
            EmptyNotice(systemImage: "clock",
                        title: "Nothing played yet",
                        message: "Games you stream show up here so you can pick them back up.")
        case .queue:
            EmptyNotice(systemImage: "text.badge.plus",
                        title: "Up next is empty",
                        message: "Queue a few games and the player can roll straight into the next one.")
        case .lists:
            EmptyView()
        case .allGames:
            EmptyNotice(systemImage: "square.grid.2x2",
                        title: "Catalog is loading",
                        message: "Cloud games will appear here when the catalog is ready.")
        }
    }

    // MARK: - Dashboard

    /// The Library opened on an empty shelf, which is why it looked empty:
    /// Favourites is empty for almost everyone, so the first thing on the
    /// screen was a notice saying there was nothing in it. The things the
    /// player actually has - what they were playing, what is queued, what
    /// they marked - are now on the screen before the shelves.
    @ViewBuilder
    private var dashboard: some View {
        if !library.recents.isEmpty, shelf != .recents {
            VStack(alignment: .leading, spacing: 10) {
                header("Jump back in", detail: "Where you left off")
                GameShelf(games: Array(library.recents.prefix(12))) { game in
                    let played = library.playtime(forGameID: game.id)
                    return played > 0 ? Format.duration(played) : nil
                }
            }
        }

        if !library.queue.isEmpty, shelf != .queue {
            VStack(alignment: .leading, spacing: 10) {
                header("Up next", detail: queueDetail)
                GameShelf(games: library.queue) { game in
                    let estimate = library.estimatedSessionLength(for: game)
                    return estimate > 0 ? "about \(Format.duration(estimate))" : nil
                }
            }
        }

        if !library.favorites.isEmpty, shelf != .favorites {
            VStack(alignment: .leading, spacing: 10) {
                header("Favorites", detail: "\(library.favorites.count) saved")
                GameShelf(games: Array(library.favorites.prefix(12)))
            }
        }
    }

    private func header(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.title3.weight(.bold))
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, Theme.pageInset)
    }

    /// How long the queue is likely to take, from how long this player
    /// usually plays.
    private var queueDetail: String {
        guard !library.queue.isEmpty else { return "" }
        let count = library.queue.count
        let estimate = library.queueEstimatedLength
        let noun = count == 1 ? "game" : "games"
        guard estimate > 0 else { return "\(count) \(noun)" }
        return "\(count) \(noun) · about \(Format.duration(estimate)) left"
    }

    // MARK: - Data

    private var source: [Game] {
        switch shelf {
        case .favorites: return library.favorites
        case .recents: return library.recents
        case .queue: return library.queue
        case .lists: return []
        case .allGames: return catalog.games
        }
    }

    /// Everything the filtered list depends on, as one value.
    ///
    /// The grid used to filter and sort the whole catalogue on every
    /// redraw - and the sort asked the library for the playtime of two
    /// games at a time, which walked the entire activity log. On a
    /// catalogue of five hundred games that was thousands of string
    /// comparisons a frame, and the grid stuttered under the thumb.
    private var refreshKey: Int {
        var hasher = Hasher()
        collectionOverview.hash(into: &hasher)
        shelf.hash(into: &hasher)
        sort.hash(into: &hasher)
        genre.hash(into: &hasher)
        collectionQuery.hash(into: &hasher)
        library.revision.hash(into: &hasher)
        catalog.revision.hash(into: &hasher)
        return hasher.finalize()
    }

    private func refresh() async {
        guard !collectionOverview, shelf != .lists else { return }
        let key = refreshKey
        let query = collectionQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            do { try await Task.sleep(for: .milliseconds(95)) } catch { return }
        }
        let all = source
        let selected = genre
        let order = sort
        let times = order == .playtime ? library.playtimeSnapshot : [:]
        let job = Task.detached(priority: .userInitiated) {
            let names = Set(all.flatMap { [$0.genre] + ($0.discovery?.categories ?? []) }).sorted()
            let options = BrowseOptions(genre: selected)
            var result = all.filter { game in
                !Task.isCancelled && options.accepts(game) &&
                    (query.isEmpty || game.title.localizedStandardContains(query) || game.genre.localizedStandardContains(query))
            }
            if !Task.isCancelled {
                switch order {
                case .custom: break
                case .title: result = BrowseOptions(order: .title).sorted(result)
                case .playtime:
                    result.sort { (times[$0.id.lowercased()] ?? 0) > (times[$1.id.lowercased()] ?? 0) }
                }
            }
            return (names, result)
        }
        let (names, result) = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
        guard !Task.isCancelled, key == refreshKey else { return }
        genres = names
        visibleGames = result
    }

    private var games: [Game] { visibleGames }
    private var availableGenres: [String] { genres }
}

/// The Lists shelf: user-made collections.
struct ListsSection: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var catalog: Catalog

    @Binding var showingNewList: Bool

    var body: some View {
        VStack(spacing: 14) {
            if library.lists.isEmpty {
                EmptyNotice(systemImage: "folder.badge.plus",
                            title: "No lists yet",
                            message: "Lists are yours to shape: a backlog, a co-op night, "
                                + "a shortlist of things to try.",
                            actionTitle: "Create a list") { showingNewList = true }
            } else {
                ForEach(library.lists) { list in
                    NavigationLink(value: list) {
                        GlassCard {
                            HStack(spacing: 14) {
                                ZStack {
                                    Circle().fill(.tint.opacity(0.18)).frame(width: 44, height: 44)
                                    Image(systemName: "folder.fill").foregroundStyle(.tint)
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(list.name)
                                        .font(.headline)
                                    Text("\(list.gameIDs.count) game\(list.gameIDs.count == 1 ? "" : "s")")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(role: .destructive) {
                            library.deleteList(list)
                        } label: {
                            Label("Delete list", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .padding(.horizontal, Theme.pageInset)
    }
}

struct ListDetailView: View {
    let list: GameList

    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var catalog: Catalog
    @EnvironmentObject private var stream: StreamCoordinator

    private let columns = [GridItem(.adaptive(minimum: 116, maximum: 190), spacing: 16)]

    var body: some View {
        ScrollView {
            let games = library.games(in: current, catalog: catalog)
            if games.isEmpty {
                EmptyNotice(systemImage: "square.stack.3d.up.slash",
                            title: "This list is empty",
                            message: "Open any game and use “Add to list” to put it here.")
            } else {
                LazyVGrid(columns: columns, spacing: 22) {
                    ForEach(games) { game in
                        GameTile(game: game) { stream.play(game) }
                            .contextMenu {
                                Button(role: .destructive) {
                                    library.toggle(game: game, inListWithID: current.id)
                                } label: {
                                    Label("Remove from list", systemImage: "minus.circle")
                                }
                            }
                    }
                }
                .padding(Theme.pageInset)
                .containerRelativeFrame(.horizontal)
            }
        }
        .followsDockScroll()
        .background { AuroraBackground() }
        .navigationTitle(current.name)
        .navigationDestination(for: Game.self) { GameDetailView(game: $0) }
    }

    /// Always read the live copy, so renames and removals are reflected.
    private var current: GameList {
        library.list(withID: list.id) ?? list
    }
}
