import SwiftUI

struct GameDetailView: View {
    @Environment(\.menuInk) private var ink
    @Environment(\.interfaceMotion) private var motion
    @Environment(\.reloadStyle) private var reload
    let game: Game

    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var catalog: Catalog
    @EnvironmentObject private var stream: StreamCoordinator

    @State private var related = [Game]()
    @State private var showingLists = false
    /// A phone held sideways has about 390 points of height; a three
    /// hundred point hero took most of the screen.
    @Environment(\.verticalSizeClass) private var heightClass

    private var heroHeight: CGFloat { heightClass == .compact ? 210 : 350 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                hero.reloadEntry(.tile).panelTravel()
                actions.reloadEntry(.row, index: 2)

                if !game.tagline.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("About").font(.headline)
                        Text(game.tagline)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, Theme.pageInset)
                }

                facts.reloadEntry(.row, index: 2)

                if !related.isEmpty {
                    VStack(alignment: .leading, spacing: 13) {
                        SectionHeader(title: "More \(game.genre)")
                            .padding(.horizontal, Theme.pageInset)
                        GameShelf(games: related)
                    }
                }
            }
            .padding(.bottom, 40)
            // The page is exactly as wide as the screen, whatever a child
            // would prefer.
            .containerRelativeFrame(.horizontal)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .followsDockScroll()
        .background { AuroraBackground() }
        .onAppear { MenuAudio.shared.play(.panel, ink.theme) }
        .task(id: catalog.index.revision) {
            let snapshot = catalog.index
            let current = game
            let games = await Task.detached { snapshot.related(to: current) }.value
            if !Task.isCancelled { related = games }
        }
        .toolbar(.visible, for: .navigationBar)
        .navigationTitle(game.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { library.togglePin(game) } label: {
                        Label(library.isPinned(game) ? "Unpin from home" : "Pin to quick launch",
                              systemImage: library.isPinned(game) ? "pin.slash" : "pin")
                    }
                    Button {
                        showingLists = true
                    } label: {
                        Label("Add to list", systemImage: "folder.badge.plus")
                    }
                    if let url = game.storeURL {
                        Link(destination: url) {
                            Label("Open on xbox.com", systemImage: "safari")
                        }
                        ShareLink(item: url) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("More actions")
            }
        }
        .sheet(isPresented: $showingLists) {
            ListPickerView(game: game)
        }
    }

    // MARK: - Hero

    private var hero: some View {
        VStack(alignment: .leading, spacing: 14) {
            GameCover(game: game, wide: true, cornerRadius: Theme.heroRadius, thumbnail: false)
                .frame(height: heightClass == .compact ? 140 : 210)
                .clipped()
            HStack(alignment: .center, spacing: 14) {
                GameCover(game: game, cornerRadius: 12)
                    .frame(width: 76, height: 101)
                VStack(alignment: .leading, spacing: 8) {
                    Text("CLOUD PLAY").font(.caption2.weight(.heavy).monospaced())
                        .tracking(2).foregroundStyle(.tint)
                    Text(reload ? game.title.uppercased() : game.title)
                        .font(reload ? ink.type(32) : .title.weight(.heavy))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(game.genre).font(.subheadline).foregroundStyle(.secondary)
                }
                .reloadEntry(.heading, index: 1)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, Theme.pageInset)
    }

    // MARK: - Actions

    private var actions: some View {
        // A plain stack. GlassEffectContainer has no intrinsic width here and
        // stretched the scroll view's content past the screen, which is what
        // pushed this page off its left edge.
        Group {
            HStack(spacing: 13) {
                Button {
                    stream.play(game)
                } label: {
                    Label(reload ? "PLAY NATIVE" : "Play native", systemImage: "play.fill")
                        .font(reload ? ink.type(23) : .headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.roundedRectangle(radius: reload ? 2 : 12))
                .tint(reload ? ink.signal : nil)

                GlassIconButton(systemImage: library.isFavorite(game) ? "heart.fill" : "heart",
                                label: library.isFavorite(game) ? "Remove favorite" : "Add favorite") {
                    withAnimation(reload ? motion.feedback : .smooth) { library.toggleFavorite(game) }
                }

                GlassIconButton(systemImage: library.isQueued(game)
                                ? "text.badge.minus" : "text.badge.plus",
                                label: library.isQueued(game) ? "Remove from Up next" : "Add to Up next") {
                    withAnimation(reload ? motion.feedback : .smooth) { library.toggleQueue(game) }
                }
            }
        }
        .padding(.horizontal, Theme.pageInset)
    }

    // MARK: - Facts

    private var facts: some View {
        // Three cards side by side leave each of them about a hundred
        // points wide on a phone, and the value has nowhere to go. They
        // are laid out in a grid that gives each of them room, and wraps
        // when there is not enough.
        ResponsiveStatGrid {
            StatChip(value: playtime > 0 ? Format.duration(playtime) : "—",
                     caption: "Your playtime",
                     systemImage: "clock.fill")
            StatChip(value: "\(sessions)",
                     caption: sessions == 1 ? "Session" : "Sessions",
                     systemImage: "play.rectangle.fill")
            StatChip(value: library.isQueued(game) ? "Queued" : "Ready",
                     caption: "Status",
                     systemImage: "cloud.fill")
        }
        .padding(.horizontal, Theme.pageInset)
    }

    private var playtime: TimeInterval { library.playtime(forGameID: game.id) }
    private var sessions: Int { library.sessions(forGameID: game.id) }

}

/// Choose which lists a game belongs to.
struct ListPickerView: View {
    let game: Game

    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var newListName = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(library.lists) { list in
                        Button {
                            library.toggle(game: game, inListWithID: list.id)
                        } label: {
                            HStack {
                                Text(list.name)
                                Spacer()
                                if library.contains(game: game, inListWithID: list.id) {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.tint)
                                        .fontWeight(.semibold)
                                }
                            }
                        }
                        .buttonStyle(ReloadPress())
                        .reloadEntry(.row)
                    }
                } header: {
                    Text(library.lists.isEmpty ? "" : "Your lists")
                }

                Section("New list") {
                    HStack {
                        TextField("Name", text: $newListName)
                        Button("Add") {
                            library.createList(named: newListName, including: game)
                            newListName = ""
                        }
                        .disabled(newListName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { AuroraBackground() }
            .navigationTitle("Add to list")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

/// Every logged session, newest first.
struct ActivityView: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var confirmingClear = false

    /// Sessions grouped under the day they started, newest first. A flat
    /// list of a hundred rows gives no sense of when anything happened.
    private var days: [(day: Date, records: [PlayRecord])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: library.activity) {
            calendar.startOfDay(for: $0.startedAt)
        }
        return grouped.keys.sorted(by: >).map { ($0, grouped[$0] ?? []) }
    }

    var body: some View {
        NavigationStack {
            List {
                if library.activity.isEmpty {
                    EmptyNotice(systemImage: "list.bullet.rectangle",
                                title: "No sessions yet",
                                message: "Sessions longer than fifteen seconds are recorded here.")
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                } else {
                    ForEach(days, id: \.day) { group in
                        Section {
                            ForEach(group.records) { record in
                                row(record)
                                    .reloadEntry(.row)
                                    .swipeActions(edge: .trailing) {
                                        Button("Delete", role: .destructive) {
                                            withAnimation { library.deleteActivity(record) }
                                        }
                                    }
                            }
                        } header: {
                            Text(heading(for: group.day))
                                .reloadEntry(.heading)
                        } footer: {
                            Text(total(of: group.records))
                        }
                        .listRowBackground(Color.primary.opacity(0.06))
                    }
                }
            }
            // Without this the list drew its own opaque background over the
            // one the rest of the app uses, and the cleared row background
            // on the empty state had nothing behind it.
            .scrollContentBackground(.hidden)
            .background { AuroraBackground() }
            .navigationTitle("Sessions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                if !library.activity.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Clear", role: .destructive) { confirmingClear = true }
                    }
                }
            }
            // Clearing threw away every session on a single press, sitting
            // right next to Done, with nothing to undo it.
            .confirmationDialog("Clear all sessions?",
                                isPresented: $confirmingClear, titleVisibility: .visible) {
                Button("Clear \(library.activity.count) sessions", role: .destructive) {
                    withAnimation { library.clearActivity() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This cannot be undone. Your playtime totals go with it.")
            }
        }
    }

    private func row(_ record: PlayRecord) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(record.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                HStack(spacing: 6) {
                    Text(record.startedAt.formatted(date: .omitted, time: .shortened))
                    // Measured while the session ran and then never shown
                    // anywhere but the weekly averages.
                    if record.averageFPS > 0 {
                        Text("·")
                        Text("\(record.averageFPS) fps")
                    }
                    if record.averageLatencyMs > 0 {
                        Text("·")
                        Text("\(record.averageLatencyMs) ms")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(Format.duration(record.seconds))
                .font(.footnote.weight(.semibold).monospacedDigit())
                .foregroundStyle(.tint)
        }
    }

    private func heading(for day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(date: .abbreviated, time: .omitted)
    }

    private func total(of records: [PlayRecord]) -> String {
        let seconds = records.reduce(0) { $0 + $1.seconds }
        let count = records.count
        return "\(count) session\(count == 1 ? "" : "s") · \(Format.duration(seconds))"
    }
}
