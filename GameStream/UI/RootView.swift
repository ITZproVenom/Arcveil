import SwiftUI
import UIKit

struct RootView: View {
    @AppStorage("appearance.reload") private var legacyReload = true
    @AppStorage("appearance.menuTheme") private var savedTheme = ""
    @State private var themeChange: ThemeChange?
    @State private var settingsPath: [SystemPage] = []
    private var theme: MenuTheme { MenuTheme.saved(savedTheme, legacyReload: legacyReload) }
    private var ink: MenuInk { MenuInk(theme: theme) }
    private var reload: Bool { theme.usesCustomMenu }
    @EnvironmentObject private var auth: XboxAuth
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var stream: StreamCoordinator
    @EnvironmentObject private var library: LibraryStore

    @StateObject private var navigator = Navigator.shared
    @AppStorage("appearance.interfaceMotion") private var animationLevel = InterfaceMotion.full
    @Environment(\.scenePhase) private var scenePhase
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var dockCompact = false
    @State private var resumeHeight: CGFloat = 46
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var keyboardVisible = false
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var showingBrowser = false
    @State private var showSignInOptions = false
    /// Whether the player is on screen.
    ///
    /// Not read straight from the coordinator, because a game can be started
    /// from a sheet. A full-screen cover cannot be presented over a sheet
    /// that is already up: the request is dropped and the tap does nothing
    /// at all. The sheet is closed first and the player follows it.
    @State private var showingPlayer = false
    @State private var selectingServer: Game?
    @State private var pendingServerLaunch: (game: Game, server: CloudServer?)?
    @State private var showingIntro = false
    @State private var showingBetaDebug = false
    @State private var settingsTapCount = 0
    @State private var lastSettingsTap: TimeInterval = 0

    /// Named MainTab, not Tab: SwiftUI's own `Tab` view is used below, and a
    /// nested type with the same name shadows it.
    enum MainTab: Hashable, CaseIterable {
        case home, library, search, stats, settings

        var sound: MenuCue {
            switch self {
            case .home: .home
            case .library: .library
            case .search: .search
            case .stats: .stats
            case .settings: .settings
            }
        }
    }

    /// Where the app goes when something outside it asks — a Shortcut, a
    /// Spotlight result, a `gamestream://` link. Keeping one object means
    /// those routes cannot each grow their own half-working navigation.
    @MainActor
    final class Navigator: ObservableObject {
        static let shared = Navigator()
        @Published var tab: MainTab = .home
        @Published var presented: Game?
        @Published var searchSeed: String?
        @Published var browseSeed: BrowseOptions?
        @Published var searchFocusRequest = 0
        private init() {}

        func show(_ game: Game) { presented = game }
        func showLibrary() { tab = .library }
        func browse(_ options: BrowseOptions) {
            searchSeed = nil
            browseSeed = options
            tab = .search
        }
        func search(_ text: String) {
            browseSeed = nil
            searchSeed = text
            tab = .search
        }
    }

    // A transition to or from Classic still honors the interface motion preference.
    private var switchMotion: InterfaceMotion {
        animationLevel.resolved(reload: true, active: scenePhase == .active, lowPower: lowPower,
                                reduced: reduceMotion || voiceOver, playing: stream.phase.isActive)
    }

    private func selectTheme(_ destination: MenuTheme) {
        guard themeChange == nil, let change = ThemeChange(from: theme, to: destination, motion: switchMotion) else { return }
        MenuAudio.shared.play(.change, destination)
        if change.motion == .off {
            savedTheme = destination.rawValue
        } else {
            themeChange = change
        }
    }

    private func apply(_ change: ThemeChange, finished: Bool) {
        guard themeChange?.id == change.id else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if savedTheme != change.target.rawValue { savedTheme = change.target.rawValue }
            if finished { themeChange = nil }
        }
    }

    private var interfaceMotion: InterfaceMotion {
        animationLevel.resolved(reload: reload, active: scenePhase == .active, lowPower: lowPower,
                                reduced: reduceMotion || voiceOver, playing: stream.phase == .playing)
    }

    var body: some View {
        ZStack {
            Group {
                if auth.state.isSignedIn {
                    shell
                } else if auth.state == .signedOut || showSignInOptions {
                    WelcomeView()
                } else {
                    startup
                }
            }
            .onChange(of: auth.state.isSignedIn) { _, ready in
                if ready { showSignInOptions = false }
            }
            .allowsHitTesting(themeChange == nil)
            .tint(reload ? ink.accent : settings.accent.color)
            .preferredColorScheme(reload ? ColorScheme.dark : settings.theme.colorScheme)
            .animation(.smooth(duration: 0.28), value: auth.state)

            // Over the top of everything, including the session check, so the
            // first thing on screen is the app rather than a spinner. It is
            // only ever shown once per cold launch.
            if showingIntro {
                IntroView(accent: reload ? ink.accent : settings.accent.color) {
                    withAnimation(.easeInOut(duration: 0.45)) { showingIntro = false }
                    IntroGate.shared.markPlayed()
                }
                .environment(\.interfaceMotion, switchMotion)
                .transition(.opacity)
                .zIndex(10)
            }
            if let change = themeChange {
                ThemeCurtain(change: change,
                             commit: { apply(change, finished: false) },
                             finish: { apply(change, finished: true) })
                    .zIndex(20)
            }
        }
        .environment(\.menuInk, ink)
        .onChange(of: scenePhase) { _, state in
            if state != .active { MenuAudio.shared.suspend() }
        }
        .onChange(of: stream.phase == .playing, initial: true) { _, playing in
            MenuAudio.shared.setStreaming(playing)
        }
        .environment(\.selectMenuTheme, selectTheme)
        .onChange(of: switchMotion) { _, mode in
            if mode == .off, let change = themeChange { apply(change, finished: true) }
        }
        .environment(\.interfaceMotion, interfaceMotion)
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .onAppear {
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            showingIntro = settings.launchIntro && !IntroGate.shared.hasPlayed
        }
    }

    /// Whether the opening animation has already run in this process.
    ///
    /// Held outside the view because SwiftUI can rebuild the root view for
    /// reasons that have nothing to do with launching: the sign-in state
    /// settling is one, and replaying the intro every time it did would be
    /// the worst version of this feature.
    @MainActor
    final class IntroGate {
        static let shared = IntroGate()
        private(set) var hasPlayed = false
        private init() {}
        func markPlayed() { hasPlayed = true }
    }

    private var startup: some View {
        ZStack {
            AuroraBackground()
            GlassCard(padding: 24) {
                VStack(spacing: 14) {
                    ProgressView().controlSize(.large)
                    Text("Checking your Xbox session…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    // A check that could not be made leaves the session
                    // unknown rather than calling it signed out, so this
                    // screen can stay up. It needs a way out.
                    if let error = auth.lastError, !auth.isChecking {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("Try again") {
                            Task { await auth.refresh(reason: "retry") }
                        }
                        .buttonStyle(.borderedProminent)
                        Button("Show sign-in options") { showSignInOptions = true }
                            .buttonStyle(.bordered)
                    }
                }
            }
        }
    }

    private var hasResumeAccessory: Bool {
        navigator.tab != .home && (library.queue.first != nil || library.recents.first != nil)
    }

    private var tabs: some View {
        TabView(selection: $navigator.tab) {
            Tab("Play", systemImage: "gamecontroller.fill", value: .home) {
                HomeView(showingBrowser: $showingBrowser)
                    .toolbar(reload ? .hidden : .automatic, for: .tabBar)
            }

            Tab("Library", systemImage: "square.stack.fill", value: .library) {
                LibraryView()
                    .toolbar(reload ? .hidden : .automatic, for: .tabBar)
            }

            Tab("Discover", systemImage: "magnifyingglass", value: .search) {
                SearchView()
                    .toolbar(reload ? .hidden : .automatic, for: .tabBar)
            }

            Tab("Insights", systemImage: "chart.bar.fill", value: .stats) {
                StatsView()
                    .toolbar(reload ? .hidden : .automatic, for: .tabBar)
            }

            Tab("Settings", systemImage: "gearshape.fill", value: .settings) {
                SettingsView(showingBrowser: $showingBrowser, path: $settingsPath, onBetaDebug: openBetaDebug)
                    .toolbar(reload ? .hidden : .automatic, for: .tabBar)
            }
        }
        .environment(\.gameStreamSessionActive, stream.phase.isActive)
    }

    @ViewBuilder
    private var nativeTabShell: some View {
        if reload {
            let compact = (dockCompact || keyboardVisible) && !voiceOver
            let visible = !keyboardVisible || heightClass != .compact || voiceOver
            // Reserve room at the end of each vertical list, never a row
            // under TabView. A scroll transition cannot resize its own viewport.
            let expandedHeight = ReloadDock.expandedHeight + (hasResumeAccessory ? resumeHeight : 0)
            let clearance = keyboardVisible && !voiceOver ? ReloadDock.compactHeight : expandedHeight
            tabs
                .environment(\.reloadDockCompact, $dockCompact)
                .environment(\.reloadDockClearance, visible ? clearance : 0)
                .environment(\.introCoversMenu, showingIntro)
                .overlay { TabStreak(selection: navigator.tab) }
                .overlay(alignment: .bottom) {
                    if visible { reloadBar(compact: compact) }
                }
                .environment(\.interfaceMotion, stream.phase.isActive ? InterfaceMotion.off : interfaceMotion)
                .onChange(of: navigator.tab) { _, _ in dockCompact = false }
                .onChange(of: heightClass) { _, _ in dockCompact = false }
                .onChange(of: voiceOver) { _, _ in dockCompact = false }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                    keyboardVisible = true
                }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                    keyboardVisible = false
                    dockCompact = false
                }
        } else if #available(iOS 26.1, *) {
            tabs.tabBarMinimizeBehavior(.onScrollDown).tabViewBottomAccessory(isEnabled: hasResumeAccessory) {
                ResumeAccessory()
            }
        } else {
            tabs.tabBarMinimizeBehavior(.onScrollDown).tabViewBottomAccessory {
                if hasResumeAccessory {
                    ResumeAccessory()
                }
            }
        }
    }

    private func reloadBar(compact: Bool) -> some View {
        VStack(spacing: 0) {
            if hasResumeAccessory && !compact {
                ResumeAccessory()
                    .frame(minHeight: 46)
                    .background(ink.panel)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: {
                        resumeHeight = $0
                    }
                    .transition(interfaceMotion == .full ? .move(edge: .bottom).combined(with: .opacity) : .opacity)
            }
            ReloadDock(selected: navigator.tab, compact: compact, resume: hasResumeAccessory) { tab in
                let repeated = navigator.tab == tab
                dockCompact = false
                navigator.tab = tab
                if tab == .settings { registerSettingsTabTap() }
                if repeated && tab == .search { navigator.searchFocusRequest &+= 1 }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .background {
            if !compact { ink.deep.ignoresSafeArea(.container, edges: .bottom) }
        }
        .animation(interfaceMotion == .off ? nil : .smooth(duration: 0.2, extraBounce: 0), value: compact)
    }

    private func openBetaDebug() {
        guard AppInfo.channel == "beta", navigator.tab == .settings, !showingBetaDebug else { return }
        settingsTapCount = 0
        lastSettingsTap = 0
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        showingBetaDebug = true
    }

    private func registerSettingsTabTap() {
        guard AppInfo.channel == "beta", navigator.tab == .settings, !showingBetaDebug else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastSettingsTap > 2 { settingsTapCount = 0 }
        lastSettingsTap = now
        settingsTapCount += 1
        if settingsTapCount == 7 { openBetaDebug() }
    }

    // Wait for the outgoing sheet's real dismissal. Guessing an animation
    // duration loses the picker or player on busy devices.
    private func presentPendingLaunch() {
        guard stream.phase.isActive || stream.serverPickerGame != nil else { return }
        if navigator.presented != nil || showingBrowser || showingBetaDebug {
            navigator.presented = nil
            showingBrowser = false
            showingBetaDebug = false
            return
        }
        if stream.phase.isActive {
            showingPlayer = true
        } else {
            selectingServer = stream.serverPickerGame
        }
    }

    private var shell: some View {
        nativeTabShell
        .background {
            NativeTabTapObserver(selectedTab: { navigator.tab }) { tab, wasSelected in
                guard !reload, navigator.tab == tab, !showingPlayer, !showingBrowser,
                      !showingBetaDebug, navigator.presented == nil else { return }
                if tab == .settings { registerSettingsTabTap() }
                if tab == .search && wasSelected { navigator.searchFocusRequest &+= 1 }
            }
            .allowsHitTesting(false)
        }
        .onChange(of: navigator.tab) { _, tab in
            if !stream.phase.isActive && !showingIntro { MenuAudio.shared.play(tab.sound, theme) }
            if tab != .settings { settingsTapCount = 0; lastSettingsTap = 0 }
        }
        .onChange(of: settingsPath) { old, new in
            if !stream.phase.isActive && themeChange == nil && navigator.tab == .settings {
                MenuAudio.shared.play(new.count < old.count ? .back : .panel, theme)
            }
        }
        .sheet(isPresented: $showingBetaDebug, onDismiss: presentPendingLaunch) { BetaDebugMenu() }
        // The player covers everything, and dismissing it always ends the
        // session cleanly so Insights and the idle timer stay correct.
        .fullScreenCover(isPresented: Binding(
            get: { showingPlayer },
            set: { presented in if !presented { stream.exit() } }
        )) {
            Group {
                if auth.usesNative { NativePlayerView() }
                else { StreamView() }
            }
                .environment(\.interfaceMotion, interfaceMotion)
                .tint(settings.accent.color)
        }
        // The servers a game can be streamed from, when the player asked to
        // be shown them before a launch. It is here and not in the player:
        // the player only appears once a session is under way, and the
        // choice has to be made before that.
        .onChange(of: stream.serverPickerGame, initial: true) { _, game in
            if game != nil { presentPendingLaunch() }
            else { selectingServer = nil }
        }
        .sheet(item: $selectingServer, onDismiss: {
            let requested = stream.serverPickerGame
            stream.serverPickerGame = nil
            defer { pendingServerLaunch = nil }
            if let launch = pendingServerLaunch, requested?.id == launch.game.id,
               auth.state.isSignedIn, !stream.phase.isActive {
                stream.launch(launch.game, on: launch.server)
            }
        }) { game in
            ServerPickerSheet(game: game) { server in
                // The picker dismisses itself before the cover is presented.
                pendingServerLaunch = (game, server)
            }
            .environmentObject(CloudServers.shared)
        }
        .onChange(of: stream.phase.isActive, initial: true) { _, active in
            guard active else {
                showingPlayer = false
                return
            }
            presentPendingLaunch()
        }
        .sheet(isPresented: $showingBrowser, onDismiss: presentPendingLaunch) {
            BrowserView()
        }
        .sheet(item: $navigator.presented, onDismiss: presentPendingLaunch) { game in
            NavigationStack {
                GameDetailView(game: game)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { navigator.presented = nil }
                        }
                    }
            }
        }
    }
}

/// The bottom accessory: resume the last game, or start what is queued.
///
/// This is the one control that is always reachable, so it never shows
/// anything the user cannot act on — with an empty library it stays away
/// rather than occupying the space with a placeholder.
struct ResumeAccessory: View {
    var compact = false
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @EnvironmentObject private var catalog: Catalog
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var stream: StreamCoordinator

    var body: some View {
        if let game = target {
            Button {
                stream.play(game)
            } label: {
                let cover = game.coverURL(using: catalog.game(id: game.id))
                if compact {
                    GameArtwork(url: cover, cornerRadius: 5, thumbnail: true)
                        .frame(width: 30, height: 36)
                        .overlay {
                            Image(systemName: "play.fill").font(.caption.bold())
                                .foregroundStyle(.white).padding(5)
                                .background(.black.opacity(0.76), in: Circle())
                        }
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                } else {
                    HStack(spacing: 11) {
                        GameArtwork(url: cover, cornerRadius: 7, thumbnail: true)
                            .frame(width: 26, height: 34)
                        VStack(alignment: .leading, spacing: 1) {
                            if placement != .inline {
                                Text(isQueued ? "Up next" : "Continue")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            Text(game.title)
                                .font(.footnote.weight(.semibold))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "play.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.tint)
                    }
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: placement == .inline ? 34 : 44)
                    .contentShape(Rectangle())
                }
            }
            .buttonStyle(ReloadPress())
            .accessibilityLabel("Play \(game.title)")
        }
    }

    private var isQueued: Bool { library.queue.first != nil }

    private var target: Game? {
        library.queue.first ?? library.recents.first
    }
}

/// Plain xbox.com, for anything the native interface does not cover.
///
/// This gets none of the player's scripts, which is why it scrolls and behaves
/// like the real site.
struct BrowserView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var reloadToken = 0

    var body: some View {
        NavigationStack {
            XboxWebView(role: .browse, url: XboxAuth.playURL, reloadToken: reloadToken)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Xbox Cloud")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            reloadToken &+= 1
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .accessibilityLabel("Reload")
                    }
                }
        }
    }
}
