import SwiftUI

struct HomeView: View {
    @Environment(\.interfaceMotion) private var motion
    @Binding var showingBrowser: Bool
    @Environment(\.gameStreamSessionActive) private var playing
    @EnvironmentObject private var catalog: Catalog
    @EnvironmentObject private var library: LibraryStore
    @State private var feed = HomeFeed()
    @ObservedObject private var native = NativePreferences.shared
    private func shows(_ id: String) -> Bool {
        !XboxAuth.shared.usesNative || !native.config.hiddenSections.contains(id.hasPrefix("genre-") ? "genre" : id)
    }
    @State private var showingActivity = false
    @State private var day = Date.now
    @State private var shuffle = 0
    @State private var previous = Set<String>()
    @State private var lastMarket: CatalogRegion?
    @State private var generating = false
    @EnvironmentObject private var settings: AppSettings

    private struct Source: Equatable {
        let catalog, personal, shuffle: Int
        let day: Date
        let playing: Bool
    }
    private var source: Source {
        Source(catalog: catalog.index.revision, personal: library.revision, shuffle: shuffle,
               day: day, playing: playing)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
                    LaunchPanel(game: feed.lead, label: feed.leadLabel, date: day,
                                browser: { showingBrowser = true }, random: surpriseMe)
                    if let error = catalog.errorMessage {
                        ErrorNotice(title: "Couldn’t refresh games", message: error) {
                            Task { await catalog.refresh() }
                        }.padding(.horizontal, Theme.pageInset)
                    } else if catalog.isLoading && feed.shelves.isEmpty {
                        ProgressView("Finding games…").padding(.horizontal, Theme.pageInset)
                    }
                    if !feed.saved.isEmpty && shows("saved") {
                        HomeShelf(title: "My games", caption: "Pinned, queued, recent and favorite",
                                  games: feed.saved, style: .personal, browse: nil)
                    }
                    mixControls.reloadEntry(.row, index: 2)
                    ForEach(feed.shelves.filter { shows($0.id) }) { shelf in
                        HomeShelf(title: shelf.title, caption: shelf.caption, games: shelf.games,
                                  style: shelf.id == "recent" || shelf.id == "coop" ? .wide : .poster,
                                  browse: destination(for: shelf))
                    }
                    if shows("activity") { activity.reloadEntry(.row) }
                }
                .padding(.bottom, 22)
                .frame(maxWidth: 1100).frame(maxWidth: .infinity)
            }
            .followsDockScroll()
            .background { AuroraBackground() }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Game.self) { GameDetailView(game: $0) }
            .sheet(isPresented: $showingActivity) { ActivityView() }
            .refreshable { await catalog.refresh() }
            .task(id: source) { await updateFeed() }
            .onAppear { updateDay() }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in updateDay() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in updateDay() }
        }
    }

    private func updateDay() {
        if !Calendar.current.isDateInToday(day) { day = .now; previous = []; shuffle = 0 }
    }

    private func updateFeed() async {
        guard !playing else { return }
        if lastMarket != settings.catalogRegion {
            feed = HomeFeed()
            previous = []
            lastMarket = settings.catalogRegion
        }
        let snapshot = catalog.index
        let saved = HomeSelections(queue: library.queue, recents: library.recents, pins: library.pinned,
                                   favorites: library.favorites, played: library.playedIDs)
        let stamp = day.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        let seed = shuffle
        let recent = previous
        let key = source
        generating = true
        let job = Task.detached(priority: .userInitiated) {
            snapshot.home(saved, day: stamp, shuffle: seed, previous: recent)
        }
        let value = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
        guard !Task.isCancelled, key == source else { return }
        generating = false
        feed = value
    }

    private func surpriseMe() {
        if let game = feed.shelves.flatMap(\.games).randomElement() ?? catalog.games.randomElement() {
            StreamCoordinator.shared.play(game)
        }
    }

    private var mixControls: some View {
        HStack(spacing: 12) {
            Button {
                RootView.Navigator.shared.browse(BrowseOptions())
            } label: {
                Label("All games · \(catalog.games.count)", systemImage: "square.grid.2x2.fill")
                    .contentTransition(.numericText())
                    .animation(motion.feedback, value: catalog.games.count)
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
            Button {
                previous = feed.suggestedIDs
                shuffle &+= 1
            } label: {
                Label("Shuffle", systemImage: "shuffle")
                    .reloadBounce(shuffle)
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
            .disabled(generating || catalog.index.count < 2)
            .accessibilityHint("Change your recommendations without starting a game")
        }
        .buttonStyle(ReloadPress()).font(.subheadline.bold())
        .foregroundStyle(.primary)
        .background(Color.primary.opacity(0.08))
        .overlay { Rectangle().fill(.secondary.opacity(0.4)).frame(width: 1).frame(height: 24).allowsHitTesting(false) }
        .padding(.horizontal, Theme.pageInset)
    }

    private func destination(for shelf: HomeFeed.Shelf) -> BrowseOptions? {
        switch shelf.id {
        case "recent": return BrowseOptions(order: .latest)
        case "coop": return BrowseOptions(filter: .coop)
        case "free": return BrowseOptions(filter: .free)
        case "rated": return BrowseOptions(filter: .rated, order: .rating)
        case "mix": return BrowseOptions()
        default: return shelf.id.hasPrefix("genre-") ? BrowseOptions(genre: shelf.title) : nil
        }
    }

    private var activity: some View {
        Button { showingActivity = true } label: {
            HStack {
                Image(systemName: "waveform.path.ecg")
                VStack(alignment: .leading, spacing: 3) {
                    Text("Activity").font(.headline)
                    Text("\(Format.duration(library.playtimeToday)) today · \(library.streakDays) day streak")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
            }
            .padding(.horizontal, Theme.pageInset).frame(minHeight: 58)
        }.buttonStyle(ReloadPress())
    }
}

/// The menu and launch strip share one game. The strip opens its details
/// while the selected command starts it immediately.
private struct LaunchPanel: View {
    @Environment(\.menuInk) private var ink
    let game: Game?
    let label: String
    let date: Date
    let browser: () -> Void
    let random: () -> Void
    @Environment(\.reloadStyle) private var reload
    @Environment(\.verticalSizeClass) private var vertical
    @Environment(\.dynamicTypeSize) private var textSize
    private var compact: Bool { vertical == .compact && !textSize.isAccessibilitySize }
    private var commands: [String] {
        [game == nil ? "Browse" : label == "Resume" ? "Resume" : "Play",
         "Library", "Discover", "Insights", "System"]
    }

    var body: some View {
        if ink.alternate {
            WorldHome(game: game, action: commands[0], launch: launch, random: random, browser: browser)
        } else { original }
    }

    private var original: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                tools
                if reload {
                    menu
                } else {
                    Spacer(minLength: 24)
                    Button { launch() } label: {
                        Label(commands[0], systemImage: "play.fill")
                            .font(.title2.bold()).padding(.horizontal, 16).frame(minHeight: 48)
                    }
                    .buttonStyle(.borderedProminent).padding(.bottom, 18)
                }
            }
            .frame(maxWidth: .infinity, minHeight: reload ? nil : 210)
            .background {
                if reload {
                    Tide(bright: true, moving: true)
                    MenuPortrait()
                } else if let game {
                    GameCover(game: game, wide: true, cornerRadius: 0, thumbnail: false)
                        .overlay(.black.opacity(0.48))
                }
            }
            .clipped()
            if let game {
                DiscoveryRow(game: game, caption: label + "  /  " + game.genre)
                    .background(reload ? ink.panel : .clear)
            }
        }
    }

    private var tools: some View {
        HStack(spacing: 0) {
            Text(date, format: .dateTime.month(.twoDigits).day(.twoDigits).weekday(.abbreviated))
                .textCase(.uppercase).font(.system(size: 18, weight: .black).width(.condensed).italic())
                .padding(.horizontal, 11).padding(.vertical, 4)
                .foregroundStyle(.black).background {
                    InkCut(inset: 7).fill(.white).shadow(color: .black, radius: 0, x: 3, y: 3)
                }
                .reloadEntry(.stamp, index: 1)
            Spacer(minLength: 4)
            if reload {
                ViewThatFits(in: .horizontal) {
                    Text("ARCVEIL").tracking(1.5).font(ink.type(19))
                        .foregroundStyle(ink.phantom ? Color.white : .black).fixedSize().padding(.trailing, 9)
                    Color.clear.frame(width: 0)
                }
            }
            HStack(spacing: 0) {
                Button(action: random) {
                    Image(systemName: "dice.fill").frame(width: 48, height: 44)
                }
                .disabled(game == nil)
                .accessibilityLabel("Play a random game")
                if !XboxAuth.shared.usesNative {
                Button(action: browser) {
                    Image(systemName: "safari.fill").frame(width: 48, height: 44)
                }
                .accessibilityLabel("Open xbox.com")
                }
            }
            .foregroundStyle(.white).background(.black.opacity(0.85), in: InkCut(inset: 7))
            .reloadEntry(.row, index: 2)
        }
        .buttonStyle(ReloadPress())
        .padding(.horizontal, 14).padding(.vertical, 4)
    }

    private var menu: some View {
        let row: CGFloat = textSize.isAccessibilitySize ? 60 : compact ? 44 : 49
        return GeometryReader { geo in
            let w = geo.size.width
            let width = min(338, w * (textSize.isAccessibilitySize ? 0.67 : 0.55))
            VStack(alignment: .leading, spacing: 0) {
                ForEach(commands.indices, id: \.self) { i in
                    Button { choose(i) } label: {
                        if ink.phantom {
                            PhantomCommandTitle(title: commands[i].uppercased(), size: min(row * 0.84, width * 0.2))
                                .frame(height: row)
                        } else {
                            Text(commands[i].uppercased())
                                .font(ink.type(min(row, width * 0.235))).tracking(-0.7)
                                .lineLimit(1).minimumScaleFactor(0.55).frame(height: row)
                        }
                    }
                    .buttonStyle(CommandStyle(primary: i == 0, index: i))
                    .reloadEntry(.command, index: i)
                    .accessibilityLabel(i == 0 ? commands[i] + " " + (game?.title ?? "") : commands[i])
                }
            }
            .frame(width: width)
            .rotationEffect(.degrees(textSize.isAccessibilitySize ? 0 : ink.phantom ? -5 : -9))
            .position(x: w * (textSize.isAccessibilitySize ? 0.635 : 0.69), y: geo.size.height * 0.5)
        }
        .frame(height: row * 5 + 42)
    }

    private func launch() {
        if let game { StreamCoordinator.shared.play(game) }
        else { RootView.Navigator.shared.browse(BrowseOptions()) }
    }

    private func choose(_ index: Int) {
        let navigator = RootView.Navigator.shared
        switch index {
        case 0: launch()
        case 1: navigator.showLibrary()
        case 2: navigator.tab = .search
        case 3: navigator.tab = .stats
        default: navigator.tab = .settings
        }
    }
}

private struct HomeShelf: View {
    @Environment(\.menuInk) private var ink
    enum Style { case personal, wide, poster }
    let title: String
    let caption: String
    let games: [Game]
    let style: Style
    let browse: BrowseOptions?
    @Environment(\.reloadStyle) private var reload
    @Environment(\.dynamicTypeSize) private var size
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.interfaceMotion) private var motion
    @State private var expanded = false
    private var width: CGFloat {
        if ink.comic { return style == .poster ? 166 : 254 }
        if size.isAccessibilitySize { return 222 }
        switch style {
        case .personal: return 154
        case .wide: return 238
        case .poster: return 136
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    if reload { ReloadHeading(text: title, size: 33) }
                    else { Text(title).font(.title2.bold()) }
                    Text(caption).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if let browse {
                    Button { RootView.Navigator.shared.browse(browse) } label: {
                        Label("All", systemImage: "arrow.up.right")
                            .font(.subheadline.bold()).frame(minWidth: 60, minHeight: 44)
                    }
                    .buttonStyle(ReloadPress())
                    .accessibilityLabel("Browse all \(title)")
                }
            }
            .padding(.horizontal, Theme.pageInset)
            .reloadEntry(.heading)
            if ink.terminal {
                VStack(spacing: 1) {
                    ForEach(Array(games.prefix(expanded ? games.count : 3))) { game in
                        DiscoveryRow(game: game, caption: detail(game))
                    }
                    if games.count > 3 {
                        Button {
                            withAnimation(motion.feedback) { expanded.toggle() }
                        } label: {
                            Text(expanded ? "−  Collapse" : "+  Show \(games.count - 3) more")
                                .font(.body.monospaced()).frame(maxWidth: .infinity, minHeight: 44)
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, Theme.pageInset)
            } else { strip.panelTravel() }
        }
    }

    private var strip: some View {
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(games) { game in
                        card(game)
                            .reloadEntry(.tile)
                            .reloadShelfMotion()
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .contentMargins(.horizontal, Theme.pageInset, for: .scrollContent)
    }

    private func detail(_ game: Game) -> String {
        if style == .personal {
            if library.isPinned(game) { return "Pinned" }
            if library.isQueued(game) { return "Queued" }
            if library.isFavorite(game) { return "Favorite" }
            return "Recently played"
        }
        if browse?.order == .latest, let date = game.discovery?.releaseDay { return date }
        if browse?.filter == .rated, let rating = game.discovery?.rating {
            return "★ " + String(format: "%.1f", rating) + " · " + game.genre
        }
        return game.discoveryCaption
    }

    private func card(_ game: Game) -> some View {
        let landscape = style != .poster
        return VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .bottomTrailing) {
                NavigationLink(value: game) {
                    GameCover(game: game, wide: landscape, cornerRadius: 10, thumbnail: style != .wide)
                        .frame(width: width, height: width * (landscape ? 0.6 : 1.34))
                }
                .accessibilityLabel(game.title)
                .contextMenu { GameCommands(game: game) }
                Button { StreamCoordinator.shared.play(game) } label: {
                    Image(systemName: "play.fill")
                        .foregroundStyle(.white).font(.subheadline.bold())
                        .frame(width: 49, height: 44)
                        .background(reload ? ink.signal : .accentColor, in: InkCut(inset: 8))
                }
                .accessibilityLabel("Play \(game.title)")
            }
            .overlay { if ink.alternate { LiveMenuArt(surface: .panel) } }
            .border(ink.comic ? Color.white : .clear, width: 3)
            .shadow(color: ink.comic ? .cyan : .clear, radius: 0, x: 3, y: 3)
            Text(game.title).font(ink.comic ? ink.type(18) : .subheadline.bold()).lineLimit(size.isAccessibilitySize ? nil : 2)
            Text(detail(game)).font(.caption).foregroundStyle(reload ? ink.accent : .secondary)
                .lineLimit(size.isAccessibilitySize ? nil : 1)
        }
        .frame(width: width, alignment: .leading)
        .buttonStyle(ReloadPress())
    }
}

private struct WorldHome: View {
    @Environment(\.menuInk) private var ink
    @Environment(\.dynamicTypeSize) private var type
    let game: Game?
    let action: String
    let launch: () -> Void
    let random: () -> Void
    let browser: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(ink.terminal ? "■  ARCVEIL   /   OS" : "ARCVEIL   #01")
                    .font(ink.type(24)).lineLimit(1).minimumScaleFactor(0.65)
                Spacer()
                Button(action: random) { Image(systemName: "dice.fill").frame(width: 44, height: 44) }
                    .disabled(game == nil).accessibilityLabel("Play a random game")
                if !XboxAuth.shared.usesNative {
                Button(action: browser) { Image(systemName: "safari.fill").frame(width: 44, height: 44) }
                    .accessibilityLabel("Open browser")
                }
            }
            .padding(.horizontal, 10)
            .foregroundStyle(ink.terminal ? ink.deep : .black)
            .background(ink.accent)
            .reloadEntry(.heading)
            if ink.terminal {
                let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    LiveMenuArt(surface: .cover)
                        .frame(width: 115, height: 168).border(ink.paper)
                        .accessibilityHidden(true).reloadEntry(.tile)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("▸  SESSION").font(.caption.monospaced()).tracking(2)
                        Text(game?.title ?? "Game catalog").font(.headline.monospaced()).lineLimit(type.isAccessibilitySize ? nil : 3)
                        play
                    }.padding(10).frame(maxWidth: .infinity, minHeight: 168, alignment: .leading)
                        .background(ink.panel).border(ink.paper)
                }.reloadEntry(.row)
                HStack {
                    shortcut("Files", "folder", 1)
                    shortcut("Search", "magnifyingglass", 2)
                }
            } else {
                if let game {
                    NavigationLink(value: game) {
                        GeometryReader { geo in
                            let split = min(geo.size.width * 0.41, 200)
                            ZStack(alignment: .leading) {
                                GameCover(game: game, wide: true, cornerRadius: 0, thumbnail: false)
                                    .frame(width: geo.size.width - split + 32, height: geo.size.height)
                                    .overlay(alignment: .bottomLeading) {
                                        Text(game.title).font(type.isAccessibilitySize ? .headline : ink.type(22))
                                            .multilineTextAlignment(.leading).lineLimit(3)
                                            .padding(7).foregroundStyle(.white).background(.black)
                                            .padding(.leading, 20).padding(.bottom, 8)
                                    }
                                    .offset(x: split - 32)
                                LiveMenuArt(surface: .cover).frame(width: split)
                                    .clipShape(ComicSplit())
                                    .overlay { ComicSplit().stroke(.white, lineWidth: 3) }
                            }
                            .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
                        }
                        .frame(height: compactHero ? 166 : 206)
                        .border(.white, width: 3)
                        .shadow(color: ink.signal, radius: 0, x: 4, y: 5)
                    }.accessibilityLabel(game.title).contextMenu { GameCommands(game: game) }
                        .reloadEntry(.tile, index: 1)
                } else {
                    LiveMenuArt(surface: .cover).frame(height: 184).border(.white, width: 3)
                }
                play
                HStack {
                    shortcut("Vault", "books.vertical.fill", 1)
                    shortcut("Explore", "magnifyingglass", 2)
                }.padding(.top, 5)
            }
        }
        .buttonStyle(ReloadPress()).padding(.horizontal, Theme.pageInset).padding(.top, 10)
        .panelTravel()
    }

    @Environment(\.verticalSizeClass) private var heroHeight
    private var compactHero: Bool { heroHeight == .compact && !type.isAccessibilitySize }

    private var play: some View {
        Button(action: launch) {
            Label(action.uppercased(), systemImage: "play.fill")
                .font(ink.type(22)).frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(.black).background(ink.accent)
        }.rotationEffect(.degrees(ink.comic ? -1 : 0)).reloadEntry(.command, index: 1)
    }

    private func shortcut(_ name: String, _ symbol: String, _ index: Int) -> some View {
        Button {
            let nav = RootView.Navigator.shared
            if index == 1 { nav.showLibrary() } else { nav.tab = .search }
        } label: {
            Label(name, systemImage: symbol).font(ink.type(20))
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(.white).background(ink.comic ? ink.signal : ink.panel)
                .border(ink.comic ? Color.white : ink.paper, width: ink.comic ? 3 : 1)
        }.reloadEntry(.command, index: index + 1)
    }
}

private struct ComicSplit: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: .zero)
        p.addLine(to: CGPoint(x: rect.width, y: 0))
        p.addLine(to: CGPoint(x: rect.width - 28, y: rect.height))
        p.addLine(to: CGPoint(x: 0, y: rect.height))
        p.closeSubpath()
        return p
    }
}
