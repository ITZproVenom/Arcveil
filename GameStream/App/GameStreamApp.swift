import SwiftUI
import UIKit
import CoreSpotlight

/// Keeps the one observer the app needs, and replaces it rather than
/// adding a second one when the app starts its work again.
@MainActor
final class MemoryWarningObserver {
    private var observer: NSObjectProtocol?

    func install() {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        observer = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                AppLog.shared.warn("app", "the system warned about memory"
                                   + (StreamCoordinator.shared.phase.isActive
                                      ? " during a stream" : ""))
                Task { await PosterCache.shared.purgeMemory() }
            }
        }
    }
}

@main
struct GameStreamApp: App {
    @Environment(\.scenePhase) private var scenePhase

    @StateObject private var auth = XboxAuth.shared
    @StateObject private var settings = AppSettings.shared
    @StateObject private var catalog = Catalog.shared
    @StateObject private var library = LibraryStore.shared
    @StateObject private var stream = StreamCoordinator.shared
    @StateObject private var rumble = ControllerRumble.shared
    /// Bumped when the catalogue's market changes, so the hidden page is
    /// asked again. The market the app reads its own list from is the
    /// phone's, but the live list - the one with the titles outside the
    /// subscription - is the service's answer, and that follows the market.
    @StateObject private var pending = PendingIntent.shared

    init() {
        // Before anything else, so the first thing that can fail is already
        // being watched.
        CrashReporter.install()
    }

    /// Keep a cold-start Shortcut until sign-in and the catalog are ready.
    @MainActor
    private func resolveIntent(_ action: DeepLink.Action) async {
        let navigator = RootView.Navigator.shared
        switch action {
        case .play(let text), .open(let text):
            let identifier = text.trimmingCharacters(in: .whitespacesAndNewlines)
            var game = DeepLink.game(for: identifier, in: catalog)
            if game == nil, !identifier.isEmpty, catalog.updatedAt == nil || catalog.isLoading {
                await catalog.refresh()
                game = DeepLink.game(for: identifier, in: catalog)
            }
            guard !Task.isCancelled, pending.request == action, auth.state.isSignedIn else { return }
            pending.request = nil
            guard !stream.phase.isActive, stream.serverPickerGame == nil else { return }
            guard let game else {
                navigator.search(identifier)
                return
            }
            if case .play = action { stream.play(game) }
            else { navigator.show(game) }
        case .search(let text):
            pending.request = nil
            navigator.search(text)
        case .library:
            pending.request = nil
            navigator.showLibrary()
        }
    }

    @ViewBuilder
    private var siteCatalog: some View {
        if auth.state.isSignedIn, !stream.phase.isActive {
            if auth.usesNative {
                Color.clear.allowsHitTesting(false).accessibilityHidden(true)
                    .task(id: settings.catalogRegion) { await auth.nativeCatalog() }
            } else {
            let region = settings.catalogRegion
            XboxWebView(role: .cloudCatalogue, url: URL(string: "https://play.xbox.com/")!,
                        onCloudCatalogue: { games in
                            guard region == settings.catalogRegion, auth.state.isSignedIn else { return }
                            CloudCatalogue.shared.absorb(games)
                        })
                .id(region)
                .opacity(0.001)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .background { siteCatalog }
                .environmentObject(auth)
                .environmentObject(settings)
                .environmentObject(catalog)
                .environmentObject(library)
                .environmentObject(stream)
                .environmentObject(rumble)
                .environmentObject(pending)
                .task { await startUp() }
                .onOpenURL { url in
                    if let action = DeepLink.action(for: url) { pending.request = action }
                }
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    if let action = DeepLink.action(for: activity) { pending.request = action }
                }
                .task(id: auth.state.isSignedIn ? pending.request : nil) {
                    guard auth.state.isSignedIn, let request = pending.request, !Task.isCancelled else { return }
                    await resolveIntent(request)
                }
                .onChange(of: scenePhase) { _, phase in
                    handle(phase)
                }
                .onChange(of: settings.catalogRegion) { _, _ in
                    catalog.selectMarket()
                    Task { await loadCatalogueIfNeeded(maximumAge: 0) }
                }
                .onChange(of: auth.state.isSignedIn) { _, signedIn in
                    if signedIn {
                        Task { await loadCatalogueIfNeeded(maximumAge: 0) }
                    } else {
                        stream.serverPickerGame = nil
                        if stream.phase.isActive { stream.exit() }
                    }
                }
                .onChange(of: settings.keepAwake) { _, keepAwake in
                    // Streaming always keeps the screen on; outside a session
                    // the preference decides.
                    if !stream.phase.isActive {
                        UIApplication.shared.isIdleTimerDisabled = keepAwake
                    }
                }
        }
    }

    /// Start-up order matters: find out whether the user can stream before
    /// deciding which screen to show, and do the slower work alongside it.
    /// The memory-warning observer.
    ///
    /// It is kept in a box rather than in a property of the app itself,
    /// because the app is a struct: a struct cannot change its own stored
    /// properties from a method without mutating itself, and the method is
    /// not called on a mutable copy.
    private let memoryWarning = MemoryWarningObserver()

    private func startUp() async {
        AppLog.shared.info("app", "Arcveil \(AppInfo.versionLine) starting")
        if let summary = CrashReporter.pendingSummary {
            AppLog.shared.error("app", "the previous run ended in \(summary); "
                                + "the report is in Settings, Diagnostics")
        }
        // The app is most likely to be reclaimed for memory mid-stream, and
        // that death runs no code of ours. A warning beforehand is the only
        // trace left, so it goes in the log rather than being ignored.
        // The observer is kept and replaced rather than added: the start-up
        // can run more than once when the scene is rebuilt, and each memory
        // warning would then be written to the log once per time it had
        // been added.
        memoryWarning.install()
        UIApplication.shared.isIdleTimerDisabled = settings.keepAwake
        rumble.start()
        Connectivity.shared.start()
        ControllerShortcuts.shared.start()
        GamepadBridge.shared.controllerChanged()

        async let session = auth.refresh(reason: "launch")
        if !auth.usesNative { await BetterXCloud.shared.refreshIfNeeded() }
        _ = await session

        if auth.state.isSignedIn, catalog.updatedAt == nil {
            await loadCatalogueIfNeeded(maximumAge: 0)
        }
    }

    /// Fetches the catalogue when what is on screen is older than
    /// `maximumAge` seconds. An empty catalogue is always old enough.
    @MainActor
    private func loadCatalogueIfNeeded(maximumAge: TimeInterval) async {
        // Launch and the sign-in change can both ask at once. Refreshing
        // twice would cancel the first fetch halfway and pay for it again.
        if catalog.isLoading { return }
        if !catalog.games.isEmpty, let updated = catalog.updatedAt,
           Date().timeIntervalSince(updated) < maximumAge {
            return
        }
        await catalog.refresh()
        SpotlightIndex.update(with: catalog.games)
    }

    private func handle(_ phase: ScenePhase) {
        switch phase {
        case .active:
            AppLog.shared.debug("app", "foreground")
            GamepadBridge.shared.attach()
            Connectivity.shared.start()
            // Coming back from the background is exactly when a token is most
            // likely to have expired.
            Task {
                guard !stream.phase.isActive else { return }
                await auth.refresh(reason: "foreground")
                // Game Pass adds and removes titles constantly, and the
                // catalogue was only ever fetched at launch: an app left
                // open for days offered games that had gone and hid ones
                // that had arrived.
                guard auth.state.isSignedIn, !stream.phase.isActive else { return }
                await loadCatalogueIfNeeded(maximumAge: 6 * 3600)
            }
        case .background:
            AppLog.shared.debug("app", "background")
            ControllerRumble.shared.stop()
            // Nothing is being watched while the app is in the background,
            // so the controller does not need to be read at all.
            GamepadBridge.shared.detach()
            Connectivity.shared.stop()
        default:
            break
        }
    }
}
