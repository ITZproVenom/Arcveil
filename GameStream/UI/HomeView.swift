import SwiftUI

struct HomeView: View {
    @Environment(\.reloadStyle) private var reload
    @EnvironmentObject private var catalog: Catalog
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var stream: StreamCoordinator
    @EnvironmentObject private var auth: XboxAuth

    @Binding var showingBrowser: Bool

    @State private var showingActivity = false
    @State private var recommendations: [Game] = []

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                    if let error = catalog.errorMessage {
                        ErrorNotice(title: "Catalog unavailable", message: error) {
                            Task { await catalog.refresh() }
                        }
                        .padding(.horizontal, Theme.pageInset)
                    } else if catalog.updatedAt == nil && catalog.isLoading {
                        LoadingNotice()
                            .padding(.horizontal, Theme.pageInset)
                    }

                    if reload {
                        ReloadMenu(game: library.queue.first ?? library.recents.first ?? catalog.featured.first,
                                   resume: library.queue.isEmpty && !library.recents.isEmpty,
                                   play: { stream.play($0) })
                    } else {
                        masthead.padding(.horizontal, Theme.pageInset)
                    }
                    if let game = library.queue.first ?? library.recents.first ?? catalog.featured.first {
                        HeroCard(game: game) { stream.play(game) }
                            .overlay(alignment: .topLeading) {
                                Text(library.queue.first?.id == game.id ? "UP NEXT" : library.recents.first?.id == game.id ? "RESUME SESSION" : "SPOTLIGHT")
                                    .font(.caption2.weight(.heavy).monospaced())
                                    .tracking(1.3)
                                    .foregroundStyle(.white)
                                    .padding(10)
                                    .background {
                                        if reload { InkCut().fill(ReloadInk.blue) }
                                        else { Capsule().fill(.black.opacity(0.65)) }
                                    }
                                    .padding(12)
                                    .allowsHitTesting(false)
                            }
                            .padding(.horizontal, Theme.pageInset)
                    }
                    if !reload { discoveryShortcuts }
                    if !library.pinned.isEmpty {
                        launchIndex("Quick launch", games: library.pinned)
                    }
                    if !recommendations.isEmpty {
                        section("For you", subtitle: "Unplayed titles in your favorite genres") {
                            GameShelf(games: recommendations, width: 154)
                        }
                    }
                    if !library.recents.isEmpty {
                        launchIndex("Recently played", games: Array(library.recents.prefix(12)))
                    }
                    if !library.queue.isEmpty {
                        launchIndex("Play queue", games: library.queue)
                    }
                    if !catalog.featured.isEmpty {
                        section("Featured games", subtitle: "Discover something new") {
                            GameShelf(games: Array(catalog.featured.prefix(12)), width: 154)
                        }
                    }
                    if !library.favorites.isEmpty {
                        launchIndex("Your favorites", games: Array(library.favorites.prefix(14)))
                    }
                    if !catalog.games.isEmpty {
                        section("Cloud catalog", subtitle: "\(catalog.games.count) available titles") {
                            GameShelf(games: popular, width: 142)
                        }
                    }
                    SectionHeader(title: "Your activity")
                        .padding(.horizontal, Theme.pageInset)
                    quickActions
                }
                .padding(.vertical, reload ? 0 : 8)
                .padding(.bottom, 36)
                // Every part of Home shares one centred column. The outer
                // frame still fills the screen; only the content is limited.
                .frame(maxWidth: Theme.homeContentMaxWidth)
                .frame(maxWidth: .infinity)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            .background { AuroraBackground() }
            .refreshable { await catalog.refresh() }
            .task(id: recommendationKey) { refreshRecommendations() }
            .navigationTitle(reload ? "" : "Arcveil")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if reload {
                    ToolbarItem(placement: .principal) {
                        Text("ARCVEIL").font(ReloadInk.type(24)).foregroundStyle(.white)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        surpriseMe()
                    } label: {
                        Image(systemName: "dice.fill")
                    }
                    .accessibilityLabel("Play something random")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingBrowser = true
                    } label: {
                        Image(systemName: "safari")
                    }
                    .accessibilityLabel("Open xbox.com")
                }
            }
            .navigationDestination(for: Game.self) { GameDetailView(game: $0) }
            .sheet(isPresented: $showingActivity) { ActivityView() }
        }
    }

    private var recommendationKey: Int {
        var hasher = Hasher()
        catalog.games.hash(into: &hasher)
        library.favorites.hash(into: &hasher)
        library.recents.hash(into: &hasher)
        library.queue.hash(into: &hasher)
        library.pinned.hash(into: &hasher)
        library.activity.hash(into: &hasher)
        return hasher.finalize()
    }

    private func refreshRecommendations() {
        let preferred = Set((library.favorites + library.recents + library.pinned).map(\.genre))
            .subtracting(["", "Cloud"])
        let excluded = Set((library.favorites + library.recents + library.queue + library.pinned).map { $0.id.lowercased() }
            + library.activity.map { $0.gameID.lowercased() })
        recommendations = Array(catalog.games.lazy.filter {
            preferred.contains($0.genre) && !excluded.contains($0.id.lowercased())
        }.prefix(12))
    }

    private var masthead: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("ARCVEIL / PLAY")
                .font(.caption2.weight(.heavy).monospaced())
                .tracking(3).foregroundStyle(Color.cyan)
            Text("Enter the cloud")
                .font(.system(.largeTitle, design: .default).weight(.heavy))
                .foregroundStyle(.white)
            Text(greeting).font(.subheadline).foregroundStyle(.white.opacity(0.8))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .frame(minHeight: 142, alignment: .leading)
        .background { ArcveilArt(name: "ArcveilPortal") }
        .clipShape(Theme.heroShape)
    }

    private func launchIndex(_ title: String, games: [Game]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: title)
            ForEach(games) { game in
                ArcadeGameRow(game: game) { stream.play(game) }
                    .contextMenu {
                        Button { library.togglePin(game) } label: {
                            Label(library.isPinned(game) ? "Unpin" : "Pin to quick launch",
                                  systemImage: library.isPinned(game) ? "pin.slash" : "pin")
                        }
                        Button { library.toggleFavorite(game) } label: {
                            Label(library.isFavorite(game) ? "Remove favorite" : "Add favorite", systemImage: "heart")
                        }
                        Button { library.toggleQueue(game) } label: {
                            Label(library.isQueued(game) ? "Remove from queue" : "Add to queue", systemImage: "text.badge.plus")
                        }
                    }
            }
        }
        .padding(.horizontal, Theme.pageInset)
    }

    // MARK: - Quick actions

    private var discoveryShortcuts: some View {
        HStack(spacing: 10) {
            shortcut("Browse games", "square.grid.2x2") {
                RootView.Navigator.shared.tab = .search
            }
            shortcut("Surprise me", "shuffle") { surpriseMe() }
        }
        .padding(.horizontal, Theme.pageInset)
    }

    private func shortcut(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 9) {
                Image(systemName: symbol).font(.title2.weight(.medium)).foregroundStyle(.tint)
                Text(title).font(.subheadline.weight(.semibold))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .modifier(CardSurfaceModifier(shape: Theme.cardShape))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private var quickActions: some View {
        // Three columns are used only when the scaled minimum fits. Narrow
        // phones and larger text naturally fall back to two columns or one.
        ResponsiveStatGrid {
            StatChip(value: Format.duration(library.playtimeToday),
                     caption: "Played today",
                     systemImage: "clock.fill")

            StatChip(value: "\(library.streakDays)",
                     caption: "Day streak",
                     systemImage: "flame.fill")

            Button {
                showingActivity = true
            } label: {
                StatChip(value: "\(library.activity.count)",
                         caption: "Sessions logged",
                         systemImage: "list.bullet.rectangle")
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityLabel("Sessions logged")
            .accessibilityValue("\(library.activity.count)")
        }
        .padding(.horizontal, Theme.pageInset)
    }

    private var popular: [Game] {
        Array(catalog.games.prefix(24))
    }

    // MARK: - Helpers

    @ViewBuilder
    private func section<Content: View>(_ title: String, subtitle: String? = nil,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Theme.headerSpacing) {
            SectionHeader(title: title, subtitle: subtitle)
                .padding(.horizontal, Theme.pageInset)
            content()
        }
    }

    private func surpriseMe() {
        guard let pick = catalog.randomGame() else { return }
        AppLog.shared.info("home", "random pick: \(pick.title)")
        stream.play(pick)
    }

    private var greeting: String {
        let name = auth.state.gamertag
        switch Calendar.current.component(.hour, from: Date()) {
        case ..<12: return name.map { "Morning, \($0)" } ?? "Good morning"
        case ..<18: return name.map { "Afternoon, \($0)" } ?? "Good afternoon"
        default: return name.map { "Evening, \($0)" } ?? "Good evening"
        }
    }
}

/// The full-width card at the top of Home.
struct HeroCard: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.reloadStyle) private var reload
    let game: Game
    let play: () -> Void

    @Environment(\.verticalSizeClass) private var heightClass
    @State private var availableWidth: CGFloat = 0

    /// A width-derived 16:9 portrait hero, with a shallower ratio and tighter
    /// limits in compact landscape. These are minimums: scaled content may
    /// always make the complete card taller.
    private var height: CGFloat {
        let compact = heightClass == .compact
        let lower: CGFloat = compact ? 180 : 190
        let upper: CGFloat = compact ? 250 : 380
        guard availableWidth > 0 else { return lower }
        let proportional = availableWidth * (compact ? 0.42 : 0.88)
        return min(max(proportional, lower), upper)
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            GameArtwork(url: game.heroURL ?? game.posterURL, cornerRadius: Theme.heroRadius)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    LinearGradient(
                        stops: [.init(color: .black.opacity(0), location: 0.3),
                                .init(color: .black.opacity(0.8), location: 1)],
                        startPoint: .top, endPoint: .bottom
                    )
                    .clipShape(Theme.heroShape)
                }

            VStack(alignment: .leading, spacing: 12) {
                Text(game.genre.uppercased())
                    .font(.caption.weight(.bold))
                    .tracking(1.4)
                    .foregroundStyle(.white.opacity(0.75))

                Text(reload ? game.title.uppercased() : game.title)
                    .font(reload ? ReloadInk.type(38) : .system(.largeTitle, design: .default).weight(.heavy))
                    .foregroundStyle(.white)
                    .lineLimit(2)

                HStack(spacing: 12) {
                        Button(action: play) {
                            HStack(spacing: Theme.iconLabelSpacing) {
                                Image(systemName: "play.fill")
                                    .frame(width: Theme.iconSlotWidth)
                                Text("Play")
                            }
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 6)
                            .frame(minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(reload ? ReloadInk.red : settings.accent.color)
                        .buttonBorderShape(.roundedRectangle(radius: reload ? 2 : 12))

                        NavigationLink(value: game) {
                            Text("Details")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 6)
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.roundedRectangle(radius: 12))
                        .tint(.white)
                }
            }
            .padding(20)
        }
        // The minimum belongs to the whole card, not just its artwork. Large
        // titles and controls can increase it without escaping the surface.
        .frame(maxWidth: .infinity, minHeight: height, alignment: .bottomLeading)
        .clipShape(RoundedRectangle(cornerRadius: reload ? 3 : Theme.heroRadius))
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            availableWidth = width
        }
    }
}
