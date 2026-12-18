import SwiftUI
import CoreMedia
import VideoToolbox

// Support for a codec is a device capability. Only WebKit can report
// whether the actual decoder chosen for this session is power efficient.
private enum HardwareVideo {
    static let h264 = VTIsHardwareDecodeSupported(kCMVideoCodecType_H264)
    static let hevc = VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)

    static func capability(for codec: String) -> String {
        switch codec {
        case "H264", "AVC": return h264 ? "Supported" : "Unavailable"
        case "H265", "HEVC": return hevc ? "Supported" : "Unavailable"
        default: return "Unknown"
        }
    }
}

/// The player: the Xbox launch page plus an overlay that reports the truth.
struct StreamView: View {
    @Environment(\.menuInk) private var ink
    @Environment(\.reloadStyle) private var reload
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var stream: StreamCoordinator
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var settings: AppSettings
    @State private var signInRoute: XboxSignInRoute?
    @State private var showingControls = false
    @State private var editingPad = false
    @State private var showingEnhancements = false
    @StateObject private var guardian = SessionGuard.shared
    @State private var hideTask: Task<Void, Never>?
    @State private var revealPage = false
    @StateObject private var recorder = StreamRecorder.shared

    @Environment(\.verticalSizeClass) private var heightClass
    @StateObject private var gamepad = GamepadBridge.shared
    @State private var scrollingHUD = false

    var body: some View {
        // While the session is starting the page can be shown as it is, with
        // the app's own loading screen out of the way. Xbox puts dialogs up
        // during a launch - the controller gate, for one - and a loading
        // screen on top of them hides the only thing that can be answered.
        //
        // It is also shown when the app is not allowed to press Play for
        // the player: then the page's own Play button is the way to start.
        let showSite = (revealPage || settings.showSiteWhileConnecting || !settings.autoStart || stream.usesLegacyBetterXCloud)
            && stream.phase.isConnecting && !stream.checkingSession

        ZStack {
            Color.black.ignoresSafeArea()

            if !stream.checkingSession && !stream.needsSignIn {
                XboxWebView(role: .stream, url: stream.launchURL,
                            reloadToken: stream.reloadToken)
                    .id(stream.reloadToken)
                    .ignoresSafeArea()
                    .opacity(stream.phase == .playing || showSite ? 1 : 0.001)
                    // Invisible is not the same as inert. While connecting, the
                    // page is still there at one thousandth opacity and was
                    // still taking touches, so a stray tap pressed something
                    // nobody could see.
                    .allowsHitTesting(stream.phase == .playing || showSite)
            }

            switch stream.phase {
            case .connecting(let detail):
                if !showSite { connecting(detail) }
            case .failed(let message):
                failure(message)
            case .playing, .idle:
                EmptyView()
            }

            // When the page is shown instead of the loading screen, the
            // player still needs to know the app is working: a small line
            // of text at the top, out of the way of the page and of its own
            // touches.
            if showSite, case .connecting = stream.phase {
                VStack {
                    Group {
                        if reload {
                            ReloadLaunchBanner(stage: stream.connectStage.index, message: stageMessage)
                        } else {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.mini)
                                Text(stageMessage).font(.caption.weight(.semibold))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color.black.opacity(0.65), in: Capsule())
                        }
                    }
                    .padding(.top, 10)
                    .allowsHitTesting(false)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity)
                .overlay(alignment: .bottomTrailing) {
                    cancelLaunch.padding(12)
                }
            }

            if stream.phase == .playing {
                // The controls hide themselves after a few seconds. The
                // statistics used to be inside them and went with them, so
                // the button that turned them on looked like it did nothing.
                // They are their own layer now and stay until turned off.
                VStack(spacing: 10) {
                    if stream.showsStatistics && !editingPad && !showingControls && !showingEnhancements && !(recorder.isRecording && recorder.route == .screen) {
                        // The statistics strip sat on top of Better
                        // xCloud's menu, which opens at the top of the
                        // screen. While that menu is open the strip is in
                        // the way.
                        if !stream.enhancementMenuOpen {
                            // Eight read-outs do not fit across a phone held in
                            // landscape. The HUD above was already given this
                            // treatment; the strip was still being clipped at the
                            // trailing edge, which hid the codec and resolution.
                            ScrollView(.horizontal) {
                                statsStrip
                            }
                            .scrollIndicators(.visible)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 8)
                            .padding(.trailing, 94)
                            .transition(.move(edge: .top).combined(with: .opacity))
                        }
                    }
                    Spacer(minLength: 0)
                }
            }

            if stream.phase == .playing, gamepad.virtualControlsEnabled, !stream.enhancementMenuOpen, !showingEnhancements {
                StreamTouchControls(bridge: gamepad, editing: $editingPad)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)
                    .onDisappear {
                        editingPad = false
                        gamepad.clearTouchInput()
                    }
            }

            // The command palette is above the virtual controller but claims
            // only its own rectangle. No gesture is attached to the game.
            if stream.phase == .playing, showingEnhancements {
                enhancementPanel
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .transition(.opacity)
            }
            if stream.phase == .playing, showingControls, !showingEnhancements, !stream.enhancementMenuOpen {
                hud
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            }

            // A guaranteed way back to the overlay. The page owns the touches
            // over the video, so there has to be something that is always
            // present and unambiguously ours.
            if stream.phase == .playing, !editingPad, !showingControls, !showingEnhancements, !stream.enhancementMenuOpen {
                VStack {
                    Button {
                        withAnimation(.smooth(duration: 0.25)) { showingControls = true }
                        scheduleHide()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.down")
                            Text("Menu")
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.black.opacity(0.45), in: Capsule())
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Show player menu")
                    .padding(.trailing, 8)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    Spacer()
                }
                .transition(.opacity)
            }

            if let notice = stream.notice {
                VStack {
                    Spacer()
                    Text(notice)
                        .font(.caption.monospaced())
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .glassEffect(.regular, in: .rect(cornerRadius: 16))
                        .padding(.bottom, 26)
                        .padding(.horizontal, 20)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.2), value: stream.notice)
        .onChange(of: stream.phase.isConnecting, initial: true) { _, connecting in
            if connecting { MenuAudio.shared.play(.connecting, ink.theme) }
            else { MenuAudio.shared.stop() }
        }
        .fullScreenCover(item: $signInRoute, onDismiss: { stream.resumeAfterSignIn() }) { method in
            SignInView(route: method, recovery: true).environmentObject(XboxAuth.shared)
        }
        .statusBarHidden(stream.phase == .playing)
        .persistentSystemOverlays(stream.phase == .playing ? .hidden : .automatic)
        // There is deliberately no tap gesture over the whole view.
        //
        // A tap recogniser on the container cancels the touches it observes
        // in the view underneath once it fires, so a single tap never
        // reached the page: the enhancement menu could be opened and seen
        // but nothing in it could be pressed, and the site's own on-screen
        // buttons were dead while the thumbstick, being a drag, still
        // worked. The controls hide themselves on a timer and the grab
        // handle above brings them back.
        .onChange(of: stream.overlayRequest) { _, _ in
            guard stream.phase == .playing, !stream.enhancementMenuOpen else { return }
            editingPad = false
            showingEnhancements = false
            withAnimation(.smooth(duration: 0.25)) { showingControls = true }
            scheduleHide()
        }
        .onChange(of: stream.enhancementMenuOpen) { _, open in
            if open {
                hideTask?.cancel()
                showingControls = false
                showingEnhancements = false
                gamepad.clearTouchInput()
            }
        }
        // Anything of the app's that is on screen would be recorded, so
        // the recorder is told about all of it and leaves those frames out.
        .onChange(of: overlayShowing, initial: true) { _, showing in
            recorder.setOverlayVisible(showing)
        }
        .onChange(of: needsLiveStats, initial: true) { _, visible in
            guard stream.phase == .playing else { return }
            XboxWebView.Registry.shared.run("window.__gsStatsHUD && window.__gsStatsHUD(\(visible));")
        }
        .onChange(of: stream.phase) { _, phase in
            scrollingHUD = false
            if phase != .playing {
                hideTask?.cancel()
                showingControls = false
                showingEnhancements = false
                gamepad.clearTouchInput()
            }
            if !phase.isConnecting { revealPage = false }
            if phase == .playing {
                stream.showsStatistics = AppSettings.shared.showStreamStats
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { gamepad.clearTouchInput() }
        }
        .onDisappear {
            hideTask?.cancel()
            gamepad.clearTouchInput()
        }
    }

    // MARK: - States

    /// Keep both layouts inside the connecting branch. The WebView and
    /// its input stay independent of all transitions in the launch UI.
    private func connecting(_ detail: String) -> some View {
        Group {
            if reload {
                ReloadLaunchPanel(game: stream.game, detail: detail,
                                  stage: stream.connectStage.index, message: stageMessage)
            } else {
                classicLaunch(detail)
            }
        }
        .transition(.identity)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 7) {
                if reload {
                    sessionClock.font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
                }
                HStack(spacing: 14) {
                    Button("Show Xbox page") { revealPage = true }
                        .buttonStyle(.glass)
                        .tint(.white)
                    cancelLaunch
                }
            }
            .padding(.bottom, 8)
        }
    }

    private func classicLaunch(_ detail: String) -> some View {
        ZStack {
            LaunchBackdrop(game: stream.game)

            GeometryReader { geometry in
                // A phone held sideways has about 390 points of height. The
                // emblem, the title, the steps and the timer together are
                // more than that, and the Cancel button - the only way out
                // of a launch that never starts - was pushed off the
                // bottom. The emblem shrinks to what is left, and the rest
                // scrolls if it still does not fit.
                let scale = min(1, max(0.52, geometry.size.height / 540))

                ScrollView {
                    VStack(spacing: max(12, 24 * scale)) {
                        LaunchEmblem(game: stream.game, scale: scale)

                        VStack(spacing: 6) {
                            Text(detail)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.center)
                            Text(stageMessage)
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.72))
                                .multilineTextAlignment(.center)
                                .animation(.smooth(duration: 0.3), value: stageMessage)
                        }

                        LaunchSteps(stage: stream.connectStage,
                                    title: stream.game?.title ?? "the game")

                        sessionClock
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    .padding(max(16, 34 * scale))
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .center)
                }
                .scrollIndicators(.visible)
            }
        }
    }

    private var cancelLaunch: some View {
        Button("Cancel") { stream.exit() }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .tint(.white)
            .accessibilityLabel("Cancel launch")
    }

    /// Update just the label, both during launch and while playing.
    private var sessionClock: some View {
        let start = stream.startedAt
        return TimelineView(.periodic(from: start ?? .now, by: 1)) { timeline in
            let seconds = stream.elapsedTime(at: timeline.date)
            Text(Format.clock(seconds))
        }
    }

    private var stageMessage: String {
        if stream.checkingSession { return "Restoring your Xbox session" }
        switch stream.connectStage {
        case .launching: return "Preparing your session…"
        case .connecting: return "Connecting to Xbox Cloud Gaming…"
        case .startingSession: return "Xbox is starting \(stream.game?.title ?? "the game")…"
        }
    }

    private func failure(_ message: String) -> some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 16) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 38))
                        .foregroundStyle(.orange)
                        .accessibilityHidden(true)
                        .reloadEntry(.stamp)
                    Text(stream.needsSignIn ? "Sign in to continue" : "The stream stopped")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 12) {
                        Button("Close") { stream.exit() }
                            .buttonStyle(.glass)
                            .buttonBorderShape(.capsule)
                            .tint(.white)
                        if stream.needsSignIn {
                            Menu("Sign in") {
                                Button("Use a passkey") { signInRoute = .passkey }
                                Button("Sign in with a code") { signInRoute = .code }
                                Button("Microsoft account") { signInRoute = .microsoft }
                                Button("Xbox sign-in") { signInRoute = .xbox }
                            }
                                .buttonStyle(.glassProminent)
                                .buttonBorderShape(.capsule)
                        } else {
                            Button("Try again") { stream.retry() }
                                .buttonStyle(.glassProminent)
                                .buttonBorderShape(.capsule)
                            if stream.usesLegacyBetterXCloud {
                                Button("Standard player") { stream.retryWithoutBetterXCloud() }
                                    .buttonStyle(.glass)
                                    .buttonBorderShape(.capsule)
                            }
                        }
                    }
                    .padding(.top, 6)
                }
                .padding(34)
                .frame(maxWidth: 460)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .center)
            }
            .scrollIndicators(.visible)
        }
    }

    // MARK: - HUD

    private var needsLiveStats: Bool {
        guard stream.phase == .playing, !stream.enhancementMenuOpen, !editingPad else { return false }
        return showingControls || showingEnhancements
            || (stream.showsStatistics && !(recorder.isRecording && recorder.route == .screen))
    }

    /// Only overlays that should pause screen recording.
    private var overlayShowing: Bool {
        stream.phase != .playing || showingControls
            || editingPad || showingEnhancements || stream.enhancementMenuOpen
    }

    private var hud: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("SESSION").font(.caption2.weight(.heavy).monospaced()).tracking(2)
                        .foregroundStyle(Color.accentColor)
                    Text(stream.game?.title ?? "Player")
                        .font(.headline).lineLimit(1)
                }
                Spacer(minLength: 4)
                Button { closeMenu() } label: {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 44, height: 44)
                        .background(.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hide player menu")
            }

            HStack(spacing: 8) {
                sessionClock.font(.caption.monospacedDigit())
                if let stats = stream.stats {
                    Circle().fill(color(for: stats.quality)).frame(width: 7, height: 7)
                    Text("\(stats.fps) fps").font(.caption.monospacedDigit())
                }
                if let remaining = guardian.remaining {
                    Text("−\(Format.clock(remaining))").font(.caption.monospacedDigit())
                        .foregroundStyle(remaining < 300 ? Color.orange : Color.white)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white.opacity(0.75))

            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    command("Reconnect", "arrow.clockwise") { stream.retry() }
                    command(gamepad.virtualControlsEnabled ? "Hide touch" : "Touch", "gamecontroller.fill",
                            active: gamepad.virtualControlsEnabled) {
                        gamepad.toggleVirtualControls()
                        closeMenu()
                    }
                    command("Edit touch", "move.3d") {
                        if !gamepad.virtualControlsEnabled { gamepad.toggleVirtualControls() }
                        closeMenu()
                        editingPad = true
                    }
                    command("Xbox guide", "logo.xbox") { closeMenu(); stream.pressGuide() }
                    command(stream.usesFullMenu ? "Better xCloud" : "Quick controls", "slider.horizontal.2.square") {
                        closeMenu()
                        stream.toggleEnhancementMenu()
                    }
                    command("Enhancements", "slider.horizontal.3") {
                        closeMenu()
                        withAnimation(.smooth(duration: 0.2)) { showingEnhancements = true }
                    }
                    command(recorder.isRecording ? "Stop clip" : "Record", "record.circle",
                            active: recorder.isRecording) {
                        closeMenu()
                        Task { let outcome = await recorder.toggle(); stream.show(notice: outcome) }
                    }
                    command("Screenshot", "camera") {
                        closeMenu()
                        Task { let outcome = await StreamCapture.capture(); stream.show(notice: outcome.message) }
                    }
                    command(stream.showsStatistics ? "Hide stats" : "Statistics", "chart.bar.xaxis", active: stream.showsStatistics) {
                        withAnimation(.smooth(duration: 0.25)) { stream.showsStatistics.toggle() }
                    }
                    if !library.queue.isEmpty {
                        command("Next game", "forward.end.fill") { stream.playNextInQueue() }
                    }
                    command("Quit game", "power", danger: true) { stream.quitGame() }
                    command("Exit player", "rectangle.portrait.and.arrow.right", danger: true) { stream.exit() }
                }
            }
            .scrollIndicators(.visible)
            .onScrollPhaseChange { _, phase in
                scrollingHUD = phase != .idle
                if scrollingHUD { hideTask?.cancel() }
                else { scheduleHide() }
            }
            if recorder.isRecording {
                Label(Format.clock(recorder.elapsed), systemImage: "record.circle.fill")
                    .font(.caption.monospacedDigit()).foregroundStyle(.red)
            }
        }
        .padding(12)
        .frame(width: 290)
        .frame(maxHeight: heightClass == .compact ? 290 : 420)
        .foregroundStyle(.white)
        .modifier(SmokeGlass(shape: RoundedRectangle(cornerRadius: 20), dark: true))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.14), lineWidth: 1).allowsHitTesting(false))
        .padding(8)
    }

    /// A native settings panel; opening it never depends on the web script.
    private var themedMenu: Bool { settings.matchStreamStyle && ink.theme.usesCustomMenu }
    private var enhancementPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("STREAM LAB").font(.caption2.weight(.heavy).monospaced()).tracking(2)
                        .foregroundStyle(themedMenu ? ink.accent : Color.accentColor)
                    Text(themedMenu ? "ENHANCEMENTS" : "Enhancements")
                        .font(themedMenu ? ink.type(23) : .headline)
                }
                Spacer()
                Button {
                    showingEnhancements = false
                } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close enhancements")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let stats = stream.stats {
                        LabeledContent("Video codec", value: stats.codec.isEmpty ? "Not reported" : stats.codec)
                        LabeledContent("Hardware support", value: HardwareVideo.capability(for: stats.codec))
                        LabeledContent("WebKit decoder", value: stats.decoderEfficiency)
                        Divider()
                    }
                    if stream.usesFullMenu { LabeledContent("Better xCloud", value: stream.betterXCloudStatus) }
                    if stream.usesLegacyBetterXCloud {
                        Text("The upstream legacy player manages picture, codec and bitrate options. Open its real settings menu to change them.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                    Toggle("Picture adjustments", isOn: $settings.enhancerEnabled)
                    if settings.enhancerEnabled {
                        enhancementSlider("Sharpness", value: $settings.sharpness, range: 0...5)
                        enhancementSlider("Saturation", value: $settings.saturation, range: 50...150)
                        enhancementSlider("Contrast", value: $settings.contrast, range: 50...150)
                        enhancementSlider("Brightness", value: $settings.brightness, range: 50...150)
                        Button("Reset picture") {
                            settings.sharpness = 0
                            settings.saturation = 100
                            settings.contrast = 100
                            settings.brightness = 100
                        }
                        .buttonStyle(.bordered)
                    }
                    Divider()
                    Toggle("Prefer HEVC", isOn: $settings.preferHEVC)
                    enhancementSlider("Bitrate cap (Mbps)", value: $settings.maxBitrateMbps, range: 0...50)
                    Text("0 = automatic. Codec and bitrate changes may require reconnecting.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Reconnect to apply") {
                        showingEnhancements = false
                        stream.retry()
                    }
                    .buttonStyle(.borderedProminent)
                    }
                    Divider()
                    if !stream.usesLegacyBetterXCloud {
                        Button(stream.usesFullMenu ? "Open Better xCloud" : "Open quick controls") {
                            showingEnhancements = false
                            stream.toggleEnhancementMenu()
                        }
                        .buttonStyle(.bordered)
                        Button("Try the legacy Xbox site") {
                            showingEnhancements = false
                            stream.reconnectWithBetterXCloud()
                        }
                        .buttonStyle(.bordered)
                        Text("The legacy site uses the official 6.x script and reconnects your game. Xbox may redirect you back.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if stream.usesLegacyBetterXCloud {
                        Button(stream.enhancementMenuOpen ? "Close upstream Better xCloud" : "Open upstream Better xCloud") {
                            showingEnhancements = false
                            stream.toggleEnhancementMenu()
                        }
                        .buttonStyle(.bordered)
                        Text("Upstream options require a compatible legacy Xbox page.")
                            .font(.caption).foregroundStyle(.secondary)
                        Button("Reconnect with standard player") {
                            showingEnhancements = false
                            stream.retryWithoutBetterXCloud()
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .font(.subheadline)
                .padding(.bottom, 8)
            }
        }
        .padding(14)
        .frame(width: 310)
        .frame(maxHeight: heightClass == .compact ? 290 : 470)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .tint(themedMenu ? ink.accent : .accentColor)
        .background {
            if themedMenu {
                if ink.alternate { WorldTexture(ink: ink).background(ink.deep) }
                else { ink.panel }
            } else { RoundedRectangle(cornerRadius: 20).fill(Theme.smokeTint) }
        }
        .overlay {
            if themedMenu { Rectangle().stroke(ink.edge, lineWidth: ink.comic ? 3 : 1).allowsHitTesting(false) }
        }
        .padding(8)
    }

    private func enhancementSlider(_ title: String, value: Binding<Int>, range: ClosedRange<Int>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title)
                Spacer()
                Text("\(value.wrappedValue)").monospacedDigit()
            }
            Slider(value: Binding(get: { Double(value.wrappedValue) },
                                  set: { value.wrappedValue = Int($0) }),
                   in: Double(range.lowerBound)...Double(range.upperBound), step: 1)
                .accessibilityLabel(title)
        }
    }

    private func closeMenu() {
        hideTask?.cancel()
        scrollingHUD = false
        withAnimation(.smooth(duration: 0.2)) { showingControls = false }
    }

    private func command(_ title: String, _ icon: String, active: Bool = false, danger: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button {
            scheduleHide()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: icon).font(.subheadline.weight(.semibold))
                Text(title).font(.caption.weight(.medium)).lineLimit(2)
            }
            .foregroundStyle(danger ? Color.red : active ? Color.accentColor : Color.white)
            .padding(9)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .background(.white.opacity(active ? 0.15 : 0.06), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    /// The statistics panel: the numbers that explain a bad session.
    /// One line rather than a card.
    ///
    /// The old panel was a six-cell grid that covered a good part of the
    /// picture, which is the opposite of what a read-out during a game is
    /// for. Everything it said still fits on one strip.
    private var statsStrip: some View {
        let stats = stream.stats ?? StreamStats()
        let mbps = Double(stats.bitrateKbps) / 1000
        return HStack(spacing: 10) {
            Circle()
                .fill(color(for: stats.quality))
                .frame(width: 7, height: 7)

            statChip("\(stats.fps)", "fps")
            if stats.bitrateKbps >= 1000 {
                statChip(String(format: "%.1f", mbps), "Mbps")
            } else {
                statChip("\(stats.bitrateKbps)", "kbps")
            }
            statChip("\(stats.rttMs)", "ms")
            statChip("\(stats.jitterMs)", "jitter")
            statChip("\(stats.decodeMs)", "decode")
            statChip("\(stats.framesDropped)", "dropped")

            if !stats.codec.isEmpty {
                Text(stats.codec)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            if !stats.resolution.isEmpty {
                Text(stats.resolution)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.65), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(statsAccessibilityLabel(stats))
    }

    private func statsAccessibilityLabel(_ stats: StreamStats) -> String {
        var parts = [label(for: stats.quality)]
        parts.append("\(stats.fps) frames per second")
        if stats.bitrateKbps >= 1000 {
            parts.append(String(format: "%.1f megabits per second", Double(stats.bitrateKbps) / 1000))
        } else {
            parts.append("\(stats.bitrateKbps) kilobits per second")
        }
        parts.append("\(stats.rttMs) milliseconds round-trip time")
        parts.append("\(stats.jitterMs) milliseconds jitter")
        parts.append("\(stats.decodeMs) milliseconds decode time")
        parts.append("\(stats.framesDropped) frames dropped")
        if !stats.codec.isEmpty { parts.append(stats.codec) }
        if !stats.resolution.isEmpty { parts.append(stats.resolution) }
        return parts.joined(separator: ", ")
    }

    private func liveValue(_ text: String, font: Font, width: CGFloat) -> some View {
        Text(text)
            .font(font.monospacedDigit())
            .lineLimit(1)
            .frame(minWidth: width, alignment: .center)
            .clipped()
    }

    private func readOutCapsule<V: View>(_ content: V) -> some View {
        content
            .padding(.horizontal, Theme.space12)
            .padding(.vertical, Theme.space8)
            .background(Color.black.opacity(0.65), in: Capsule())
    }

    private func statChip(_ value: String, _ caption: String) -> some View {
        HStack(spacing: 3) {
            Text(value)
                .font(.caption.weight(.bold).monospacedDigit())
                .contentTransition(.numericText())
            Text(caption)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func color(for quality: StreamStats.Quality) -> Color {
        switch quality {
        case .good: return .green
        case .fair: return .yellow
        case .poor: return .red
        }
    }

    private func label(for quality: StreamStats.Quality) -> String {
        switch quality {
        case .good: return "Connection looks good"
        case .fair: return "Connection is workable"
        case .poor: return "Connection is struggling"
        }
    }

    /// Keep the command palette available while the player is scrolling.
    private func scheduleHide() {
        hideTask?.cancel()
        guard !scrollingHUD else { return }
        hideTask = Task {
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, !scrollingHUD,
                  stream.phase == .playing else { return }
            withAnimation(.smooth(duration: 0.3)) { showingControls = false }
        }
    }
}

// MARK: - Launch sequence

/// The animated backdrop behind the launch screen: the game's hero art,
/// blurred and slowly breathing, under a mesh gradient whose points drift
/// over time in the accent colour. Reduce Motion freezes both.
struct LaunchBackdrop: View {
    let game: Game?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        ZStack {
            Color.black

            if let art = game?.heroURL ?? game?.posterURL {
                if reduceMotion {
                    GameArtwork(url: art, cornerRadius: 0)
                        .blur(radius: 46)
                        .scaleEffect(1.15)
                        .overlay(Color.black.opacity(0.2))
                } else {
                    // A full-screen blur is expensive to redraw, and this
                    // runs for as long as the launch takes. Twenty-four
                    // frames a second is smooth enough for a slow breath,
                    // and the blur is lighter than it was.
                    TimelineView(.animation(minimumInterval: 1 / 24)) { context in
                        let t = context.date.timeIntervalSince1970
                        let s = 1.12 + 0.05 * CGFloat(sin(t * 0.45))
                        GameArtwork(url: art, cornerRadius: 0)
                            .blur(radius: 46)
                            .scaleEffect(s)
                            .offset(x: 14 * CGFloat(sin(t * 0.3)), y: 10 * CGFloat(cos(t * 0.23)))
                            .overlay(Color.black.opacity(0.2))
                    }
                }
            }

            if reduceMotion {
                MeshGradient(width: 3, height: 3, points: Self.midPoints, colors: mesh)
                    .opacity(0.5)
            } else {
                TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                    MeshGradient(width: 3, height: 3,
                                 points: Self.driftingPoints(context.date.timeIntervalSince1970),
                                 colors: mesh)
                }
                .opacity(0.5)
            }

            LinearGradient(colors: [.black.opacity(0.6), .black.opacity(0.25), .black.opacity(0.7)],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }

    private var mesh: [Color] {
        let accent = settings.accent.color
        return [
            accent.opacity(0.6), accent.opacity(0.25), Color.black,
            accent.opacity(0.35), Color.black.opacity(0.75), accent.opacity(0.45),
            Color.black, accent.opacity(0.22), Color.black.opacity(0.9)
        ]
    }

    private static func driftingPoints(_ t: TimeInterval) -> [SIMD2<Float>] {
        let a = Float(sin(t * 0.7)), b = Float(cos(t * 0.5)), c = Float(sin(t * 0.9 + 1.7))
        return [
            .init(0, 0), .init(0.5 + 0.12 * a, 0), .init(1, 0),
            .init(0, 0.5), .init(0.5 + 0.10 * b, 0.5 + 0.06 * c), .init(1, 0.5),
            .init(0, 1), .init(0.5 - 0.12 * c, 1), .init(1, 1)
        ]
    }

    private static let midPoints: [SIMD2<Float>] = [
        .init(0, 0), .init(0.55, 0), .init(1, 0),
        .init(0, 0.5), .init(0.5, 0.55), .init(1, 0.5),
        .init(0, 1), .init(0.45, 1), .init(1, 1)
    ]
}

/// The poster at the centre of the launch screen, wrapped in an orbiting
/// energy ring with a pulsing glow behind it.
struct LaunchEmblem: View {
    let game: Game?
    /// Shrinks the emblem when there is not the height for it, which is what
    /// a phone held sideways gives.
    var scale: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        ZStack {
            if reduceMotion {
                Circle()
                    .fill(settings.accent.color.opacity(0.32))
                    .blur(radius: 46 * scale)
                    .frame(width: 190 * scale, height: 190 * scale)
            } else {
                TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                    let s = 1 + 0.07 * sin(context.date.timeIntervalSince1970 * 2.2)
                    Circle()
                        .fill(settings.accent.color.opacity(0.32))
                        .blur(radius: 46 * scale)
                        .frame(width: 190 * scale * CGFloat(s),
                               height: 190 * scale * CGFloat(s))
                }
            }

            ZStack {
                if reduceMotion {
                    Circle()
                        .stroke(settings.accent.color.opacity(0.85), lineWidth: 3)
                        .frame(width: 178 * scale, height: 178 * scale)
                } else {
                    // The ring turns once a second; redrawing a gradient at
                    // sixty frames a second is work for nothing.
                    TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                        let angle = context.date.timeIntervalSince1970 * 100
                        Circle()
                            .trim(from: 0, to: 0.72)
                            .stroke(
                                AngularGradient(
                                    colors: [settings.accent.color, .clear,
                                             settings.accent.color.opacity(0.5), .clear],
                                    center: .center,
                                    startAngle: .degrees(angle),
                                    endAngle: .degrees(angle + 300)),
                                style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .frame(width: 178 * scale, height: 178 * scale)
                    }
                }

                GameArtwork(url: game?.posterURL ?? game?.heroURL, cornerRadius: 22)
                    .frame(width: 118 * scale, height: 158 * scale)
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .stroke(.white.opacity(0.25), lineWidth: 1))
                    .shadow(color: settings.accent.color.opacity(0.5), radius: 24, y: 8)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(game?.title ?? "the game")
    }
}

/// Real launch progress as a checklist: each row ticks over as the stream
/// coordinator advances, and the current row pulses.
struct LaunchSteps: View {
    let stage: StreamCoordinator.ConnectStage
    let title: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var rows: [(String, Int)] {
        [("Launch \(title)", 0),
         ("Connect to Xbox Cloud Gaming", 1),
         ("Start the stream session", 2)]
    }

    private var current: Int { min(stage.index, 2) }

    var body: some View {
        VStack(spacing: 10) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 10) {
                    stepIcon(row.1)
                        .frame(width: 18)
                    Text(row.0)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(row.1 < current ? .white.opacity(0.5) : .white)
                        .animation(.smooth(duration: 0.25), value: current)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder
    private func stepIcon(_ index: Int) -> some View {
        if index < current {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        } else if index == current {
            if reduceMotion {
                Circle().fill(.white).frame(width: 10, height: 10)
            } else {
                TimelineView(.animation(minimumInterval: 1 / 20)) { context in
                    let s = 1 + 0.35 * (0.5 + 0.5 * sin(context.date.timeIntervalSince1970 * 4))
                    Circle().fill(.white)
                        .frame(width: 10 * CGFloat(s), height: 10 * CGFloat(s))
                }
            }
        } else {
            Circle().stroke(.white.opacity(0.35), lineWidth: 2)
                .frame(width: 10, height: 10)
        }
    }
}
