import SwiftUI
import UIKit

enum SystemPage: String, CaseIterable, Identifiable {
    case account = "Account"
    case appearance = "Appearance"
    case streaming = "Streaming"
    case player = "Better xCloud"
    case picture = "Picture"
    case network = "Connection"
    case touch = "Touch controls"
    case controller = "Controller"
    case haptics = "Rumble"
    case catalog = "Catalog"
    case session = "Session"
    case clips = "Clips"
    case storage = "Storage"
    case about = "About"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .account: "person.crop.circle"
        case .appearance: "paintbrush.fill"
        case .streaming: "play.rectangle.fill"
        case .player: "cloud.fill"
        case .picture: "slider.horizontal.3"
        case .network: "wifi"
        case .touch: "hand.tap.fill"
        case .controller: "gamecontroller.fill"
        case .haptics: "waveform"
        case .catalog: "globe"
        case .session: "timer"
        case .clips: "record.circle"
        case .storage: "internaldrive.fill"
        case .about: "info.circle.fill"
        }
    }

    var keywords: String {
        switch self {
        case .account: "sign out login session profile microsoft xbox browser gamertag"
        case .appearance: "sound audio volume nier automata spider verse comic terminal reload persona 3 5 phantom royal classic themes intro opening animations interface full subtle effects transitions classic theme artwork portrait atlus background motion card surface backdrop glow accent colors dark light"
        case .streaming: "resolution video quality 1080p 720p bitrate data cellular limit bandwidth"
        case .player: "bx player native controls legacy standard reinstall menus style restore"
        case .picture: "video enhancements sharpness brightness contrast saturation codec hevc h.265 decoder"
        case .network: "server region queue wifi ping test latency jitter preflight reconnect adaptive quality"
        case .touch: "screen gamepad hide controller layout buttons"
        case .controller: "sticks invert dpad overlay view button gamepad"
        case .haptics: "vibration intensity phone fallback haptics test report controller"
        case .catalog: "market catalogue country region games refresh"
        case .session: "mute ads audio sound free tier start launch xbox page loading statistics fps panel awake battery timer time limit"
        case .clips: "microphone audio recording quality video duration stop bitrate"
        case .storage: "clear cache artwork history activity recent delete"
        case .about: "diagnostics log report crash version build device"
        }
    }
}

struct SettingsView: View {
    @Environment(\.menuInk) private var ink
    @Binding var showingBrowser: Bool
    @Binding var path: [SystemPage]
    var onBetaDebug: () -> Void = {}
    @Environment(\.reloadStyle) private var reload
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var auth: XboxAuth
    @FocusState private var focused: Bool
    @State private var query = ""

    private var matches: [SystemPage] {
        let words = query.split(whereSeparator: \.isWhitespace)
        return SystemPage.allCases.filter { item in
            let terms = item.rawValue + " " + item.keywords
            return words.allSatisfy { terms.localizedStandardContains(String($0)) }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    IndexHeading(title: reload ? "System" : "Settings", number: "05",
                                 subtitle: auth.state.gamertag ?? "Arcveil")
                        .contentShape(Rectangle())
                        .onTapGesture(count: 7) { if AppInfo.channel == "beta" { onBetaDebug() } }
                    IndexField(prompt: "Find a setting", text: $query, focus: $focused)
                    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        group("Playback", [.streaming, .player, .picture, .network])
                        group("Input", [.touch, .controller, .haptics])
                        group("Personal", [.account, .appearance, .catalog, .session])
                        group("Device", [.clips, .storage, .about])
                    } else if matches.isEmpty {
                        Text("No settings found").foregroundStyle(.secondary).padding(.vertical)
                    } else {
                        group("Matches", matches)
                    }
                }
                .padding(.horizontal, Theme.pageInset).padding(.bottom, 24)
                .frame(maxWidth: Theme.readingWidth).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .followsDockScroll()
            .background { AuroraBackground() }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: SystemPage.self) { page in
                PreferenceScreen(page: page, showingBrowser: $showingBrowser)
            }
        }
    }

    private func group(_ title: String, _ pages: [SystemPage]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if ink.alternate {
                ReloadHeading(text: ink.terminal ? "▣  " + title : title, size: 26)
            } else if reload {
                Text(title.uppercased()).font(ink.type(25)).foregroundStyle(.black)
                    .padding(.horizontal, 16).background {
                        InkCut(inset: 7).fill(ink.accent)
                            .shadow(color: ink.shade, radius: 0, x: 3, y: 3)
                    }
                    .accessibilityAddTraits(.isHeader)
                    .reloadEntry(.heading)
            } else { Text(title).font(.headline) }
            ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                NavigationLink(value: page) {
                    HStack(spacing: 12) {
                        Image(systemName: page.icon).frame(width: 26).foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(page.rawValue).font(.headline)
                            Text(summary(page)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.subheadline.bold())
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .background(reload ? ink.panel : Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: reload ? 2 : 12))
                    .overlay(alignment: .trailing) {
                        if reload && !ink.alternate { InkCut(inset: 5).fill(ink.edge).frame(width: 7).frame(height: 30).accessibilityHidden(true) }
                    }
                    .contentShape(Rectangle())
                }.buttonStyle(ReloadPress())
                    .overlay { Rectangle().stroke(ink.comic ? Color.white : .clear, lineWidth: 2).allowsHitTesting(false) }
                    .padding(.leading, ink.comic && index.isMultiple(of: 2) ? 14 : 0)
                    .reloadEntry(.row, index: index + 1).panelTravel()
            }
        }.padding(.top, 4)
    }

    private func summary(_ page: SystemPage) -> String {
        switch page {
        case .account: return auth.state.gamertag ?? "Xbox session"
        case .appearance: return reload ? ink.theme.title : "Classic · " + settings.theme.title
        case .streaming: return settings.quality.title + " · " + (settings.maxBitrateMbps == 0 ? "Unlimited" : "\(settings.maxBitrateMbps) Mbps")
        case .player: return XboxAuth.shared.usesNative ? "Native streaming beta" : (settings.legacyBetterXCloud ? "Legacy player" : "Player and menu options")
        case .picture: return settings.enhancerEnabled ? "Codec and image adjustments" : "Enhancements off"
        case .network: return settings.region.title + " · Servers and connection test"
        case .touch: return settings.touchControls.title
        case .controller: return "Sticks, D-pad and overlay"
        case .haptics: return settings.rumbleEnabled ? "Intensity and vibration test" : "Off"
        case .catalog: return settings.catalogRegion.title + " · Region and refresh"
        case .session: return "Startup, statistics and time limit"
        case .clips: return "\(settings.recordingBitrateMbps) Mbps · \(settings.recordingLimitMinutes) min"
        case .storage: return "Artwork and play history"
        case .about: return "Arcveil \(AppInfo.versionLine) · Diagnostics"
        }
    }
}

/// Only the active destination constructs controls and observes its services.
private struct PreferenceScreen: View {
    let page: SystemPage
    @Binding var showingBrowser: Bool
    @Environment(\.reloadStyle) private var reload
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if reload {
                    ReloadHeading(text: page.rawValue, size: 43)
                }
                content
            }
            .padding(.horizontal, Theme.pageInset).padding(.bottom, 24)
            .frame(maxWidth: Theme.readingWidth).frame(maxWidth: .infinity)
        }
        .followsDockScroll()
        .background { AuroraBackground() }
        .navigationTitle(reload ? "System" : page.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .account: AccountPreferences(showingBrowser: $showingBrowser)
        case .appearance: AppearancePreferences()
        case .streaming: streaming
        case .player: PlayerPreferences()
        case .picture: PicturePreferences()
        case .network: ConnectionPreferences()
        case .touch: TouchPreferences()
        case .controller: controller
        case .haptics: RumblePreferences()
        case .catalog: CatalogPreferences()
        case .session: session
        case .clips: clips
        case .storage: StoragePreferences()
        case .about: AboutPreferences()
        }
    }

    @ViewBuilder private var streaming: some View {
        OptionGroup("Video") {
            Choice("Quality", $settings.quality, title: \.title)
            Level("Bitrate limit", $settings.maxBitrateMbps, 0...50, unit: " Mbps", zero: "Unlimited")
            Hint("Quality and bitrate apply when you start your next game.")
        }
        OptionGroup("Mobile data") {
            Toggle("Use less data on cellular", isOn: $settings.limitOnCellular)
            if settings.limitOnCellular {
                Level("Cellular limit", $settings.cellularBitrateMbps, 2...10, unit: " Mbps")
                Hint("Metered connections use up to 720p and the lower of your two bitrate limits.")
            }
            ConnectionLabel()
        }
    }

    @ViewBuilder private var controller: some View {
        OptionGroup("Sticks") {
            Toggle("Invert left stick vertically", isOn: $settings.invertLeftStick)
            Toggle("Invert right stick vertically", isOn: $settings.invertRightStick)
            Toggle("Use left stick as D-pad", isOn: $settings.stickAsButtons)
        }
        OptionGroup("Shortcuts") {
            Toggle("Double-press View for overlay", isOn: $settings.overlayButtonEnabled)
            Hint("The game still receives the View button.")
            NavigationLink(value: SystemPage.haptics) { Label("Rumble and controller test", systemImage: "waveform") }
        }
    }

    @ViewBuilder private var session: some View {
        if !XboxAuth.shared.usesNative {
        OptionGroup("Launch") {
            Toggle("Start the game automatically", isOn: $settings.autoStart)
            Toggle("Show Xbox page during launch", isOn: $settings.showSiteWhileConnecting)
            Hint("Enable the Xbox page to answer sign-in and controller prompts during launch.")
            Toggle("Mute launch ads", isOn: $settings.muteLaunchAds)
            Hint("Silences separate videos and audio during launch. Ads mixed into the game stream may still play sound.")
        }
        }
        OptionGroup("While playing") {
            if XboxAuth.shared.usesNative { NativeHUDToggle() }
            else { Toggle("Show stream statistics", isOn: $settings.showStreamStats) }
            Toggle("Keep the screen awake", isOn: $settings.keepAwake)
            Toggle("Warn on low battery", isOn: $settings.batteryGuard)
            Level("Session limit", $settings.sessionLimitMinutes, 0...240, step: 15, unit: " min", zero: "Off")
            Hint("When a limit is set, the game ends after warnings at five minutes and one minute.")
        }
    }

    @ViewBuilder private var clips: some View {
        OptionGroup("Recording") {
            Level("Quality", $settings.recordingBitrateMbps, 4...40, step: 2, unit: " Mbps")
            Level("Stop after", $settings.recordingLimitMinutes, 1...30, unit: " min")
            Toggle("Record your voice", isOn: $settings.recordMicrophone)
            Hint("The microphone applies to screen capture. Clips captured directly from the stream include only game audio and video.")
        }
    }
}

private struct OptionGroup<Content: View>: View {
    @Environment(\.menuInk) private var ink
    let title: String
    let content: Content
    @Environment(\.reloadStyle) private var reload

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(reload ? title.uppercased() : title)
                .font(reload ? ink.type(25) : .headline)
                .foregroundStyle(reload ? ink.accent : .primary)
                .accessibilityAddTraits(.isHeader)
            Divider()
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .modifier(CardSurfaceModifier(shape: Theme.cardShape))
        .reloadEntry(.row, index: 1)
    }
}

private struct Hint: View {
    let value: String
    init(_ value: String) { self.value = value }
    var body: some View {
        Text(value).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct Choice<Value: CaseIterable & Hashable>: View {
    let label: String
    @Binding var value: Value
    let title: KeyPath<Value, String>

    init(_ label: String, _ binding: Binding<Value>, title: KeyPath<Value, String>) {
        self.label = label
        _value = binding
        self.title = title
    }

    var body: some View {
        LabeledContent(label) {
            Picker(label, selection: $value) {
                ForEach(Array(Value.allCases), id: \.self) { entry in
                    Text(entry[keyPath: title]).tag(entry)
                }
            }.pickerStyle(.menu).labelsHidden()
        }.frame(minHeight: 44)
    }
}

/// Keep intermediate drag values local. Each setting is persisted once
/// when the finger lifts. Accessibility steps still apply immediately.
private struct Level: View {
    let label: String
    @Binding var value: Int
    let limits: ClosedRange<Int>
    let step: Int
    let unit: String
    let zero: String?
    @State private var draft: Int?
    @State private var dragging = false

    init(_ label: String, _ binding: Binding<Int>, _ range: ClosedRange<Int>,
         step: Int = 1, unit: String = "", zero: String? = nil) {
        self.label = label
        _value = binding
        limits = range
        self.step = step
        self.unit = unit
        self.zero = zero
    }

    var body: some View {
        let number = draft ?? value
        let display = number == 0 ? (zero ?? "0" + unit) : "\(number)" + unit
        VStack(spacing: 3) {
            LabeledContent(label, value: display).monospacedDigit()
            Slider(value: Binding(
                get: { Double(draft ?? value) },
                set: { if dragging { draft = Int($0.rounded()) } else { value = Int($0.rounded()) } }
            ), in: Double(limits.lowerBound)...Double(limits.upperBound), step: Double(step),
                   onEditingChanged: { editing in
                dragging = editing
                if !editing { commit() }
            })
            .accessibilityLabel(label).accessibilityValue(display)
        }.onDisappear { commit() }
    }

    private func commit() {
        if let draft, draft != value { value = draft }
        draft = nil
    }
}

private struct AccountPreferences: View {
    @Binding var showingBrowser: Bool
    @EnvironmentObject private var auth: XboxAuth
    @State private var signOut = false
    var body: some View {
        OptionGroup("Xbox") {
            Label(auth.state.gamertag ?? "Signed in", systemImage: "person.crop.circle.fill").font(.headline)
            Button { Task { await auth.refresh(reason: "settings") } } label: {
                Label(auth.isChecking ? "Checking…" : "Check session", systemImage: "arrow.clockwise")
            }.disabled(auth.isChecking)
            if !auth.usesNative { Button { showingBrowser = true } label: { Label("Open xbox.com", systemImage: "safari") } }
            Divider()
            Button("Sign out", role: .destructive) { signOut = true }
                .confirmationDialog("Sign out of Xbox?", isPresented: $signOut, titleVisibility: .visible) {
                    Button("Sign out", role: .destructive) { Task { await auth.signOut() } }
                } message: {
                    Text(auth.usesNative ? "Arcveil will remove its native sign-in from Keychain. Your library and activity stay on this device." : "Xbox and Microsoft cookies will be cleared. Your library and activity stay on this device.")
                }
        }.buttonStyle(.bordered)
    }
}

private struct AppearancePreferences: View {
    @State private var preview = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var soundNote: String?
    @State private var previewCue: MenuCue = .opening
    @AppStorage("appearance.audio") private var audio = true
    @AppStorage("appearance.audioVolume") private var volume = 0.6
    @AppStorage("appearance.interfaceMotion") private var animationLevel = InterfaceMotion.full
    @AppStorage("appearance.reloadMotion") private var motion = AppSettings.BackgroundMotion.gentle
    @Environment(\.menuInk) private var ink
    @Environment(\.reloadStyle) private var reload
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        OptionGroup("Theme") {
            ThemePicker()
                .task(id: ink.theme) {
                    // Warm only the chosen portrait while Appearance is visible.
                    if let url = ink.theme.portrait { _ = await PosterCache.shared.image(for: url) }
                }
            if let page = ink.theme.artworkPage {
                Link(ink.phantom ? "Persona 5 Royal artwork · © ATLUS / SEGA" : "Persona 3 Reload artwork · © ATLUS / SEGA",
                     destination: page).font(.footnote)
                Hint("The artwork loads from \(page.host ?? "ATLUS") and is cached on this device.")
            }
        }
        OptionGroup("Interface") {
            Toggle("Opening animation", isOn: $settings.launchIntro)
            Button("Preview opening") { preview = true }
                .fullScreenCover(isPresented: $preview) {
                    IntroView(accent: reload ? ink.accent : settings.accent.color) { preview = false }
                        .environment(\.menuInk, ink)
                        .environment(\.interfaceMotion, animationLevel.resolved(
                            reload: true, active: true, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
                            reduced: reduceMotion || voiceOver, playing: false))
                }
            Toggle("Menu sounds", isOn: $audio)
                .onChange(of: audio) { _, enabled in if !enabled { MenuAudio.shared.suspend(); soundNote = nil } }
            if audio {
                Slider(value: $volume, in: 0...1, step: 0.05) { Text("Menu volume") }
                    minimumValueLabel: { Image(systemName: "speaker.fill") }
                    maximumValueLabel: { Image(systemName: "speaker.wave.3.fill") }
                HStack {
                    Menu {
                        ForEach(MenuCue.allCases, id: \.self) { cue in
                            Button {
                                previewCue = cue
                                MenuAudio.shared.play(cue, ink.theme) { soundNote = $0 }
                            } label: {
                                if cue == previewCue { Label(cue.title, systemImage: "checkmark") }
                                else { Text(cue.title) }
                            }
                        }
                    } label: {
                        Label(previewCue.title, systemImage: "waveform")
                            .frame(minHeight: 44)
                    }
                    .accessibilityLabel("Choose a sound to preview")
                    .accessibilityValue(previewCue.title)
                    Spacer()
                    Button {
                        MenuAudio.shared.play(previewCue, ink.theme) { soundNote = $0 }
                    } label: {
                        Label("Preview", systemImage: "play.fill")
                            .frame(minHeight: 44)
                    }
                }
                .buttonStyle(.borderless)
                if let soundNote { Hint(soundNote) }
                Hint("Choose a sound to hear it in this theme. Menu sounds use media volume, even in Silent Mode, and stop during gameplay.")
            }
            Choice("Interface motion", $animationLevel, title: \.title)
            if reload {
                Choice("Background motion", $motion, title: \.title)
                Hint("Full keeps the background, home artwork and panel accents moving. Choose Flowing for faster motion. Subtle keeps short fades and tap feedback. Motion pauses during play, in Low Power Mode and with Reduce Motion.")
            }
        }
        if !reload {
            OptionGroup("Classic") {
                Choice("Mode", $settings.theme, title: \.title)
                Choice("Card surface", $settings.cardSurface, title: \.title)
                Choice("Motion", $settings.backgroundMotion, title: \.title)
                Choice("Glow", $settings.glowIntensity, title: \.title)
            }
            OptionGroup("Backdrop") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 122))]) {
                    ForEach(AppSettings.Backdrop.allCases) { backdrop in
                        Button { settings.backdrop = backdrop } label: {
                            HStack {
                                Text(backdrop.title).font(.caption.bold())
                                if settings.backdrop == backdrop { Image(systemName: "checkmark") }
                            }
                            .foregroundStyle(.white).padding(.horizontal, 5)
                            .frame(maxWidth: .infinity, minHeight: 60)
                            .background {
                                LinearGradient(colors: backdrop.previewColors(accent: settings.accent.color),
                                               startPoint: .topLeading, endPoint: .bottomTrailing)
                                    .overlay(.black.opacity(0.25))
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain)
                    }
                }
            }
            OptionGroup("Accent") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 60))]) {
                    ForEach(AppSettings.Accent.allCases) { accent in
                        Button { settings.accent = accent } label: {
                            VStack {
                                Circle().fill(accent.color).frame(width: 44, height: 44)
                                    .overlay {
                                        if settings.accent == accent { Image(systemName: "checkmark").foregroundStyle(.white) }
                                    }
                                Text(accent.title).font(.caption)
                            }
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

private struct PlayerPreferences: View {
    @EnvironmentObject private var auth: XboxAuth
    @AppStorage("arcveil.nativePlayerOnly") private var native = false
    @EnvironmentObject private var settings: AppSettings
    @State private var installing = false
    @State private var restored: Bool?
    @State private var confirm = false

    var body: some View {
        OptionGroup("Native streaming beta") {
            NativeBetaControls()
        }
        if !auth.usesNative {
        OptionGroup("Player") {
            Toggle("Legacy Xbox player", isOn: $settings.legacyBetterXCloud)
            Toggle("Use native controls only", isOn: $native).disabled(settings.legacyBetterXCloud)
            Toggle("Match menus to Arcveil", isOn: $settings.matchStreamStyle)
            Hint(settings.legacyBetterXCloud ? "The legacy player uses the official Better xCloud script where the older Xbox site is available." :
                 native ? "The standard player will skip Better xCloud on your next launch." :
                 "During a game, open Menu → Better xCloud to use the full community port.")
        }
        OptionGroup("Legacy script") {
            LabeledContent("Version", value: BetterXCloud.shared.version ?? "Unavailable")
            Button(installing ? "Restoring…" : "Reinstall Better xCloud") { confirm = true }
                .buttonStyle(.bordered).disabled(installing)
                .confirmationDialog("Restore Better xCloud?", isPresented: $confirm, titleVisibility: .visible) {
                    Button("Reinstall", role: .destructive) {
                        installing = true
                        Task {
                            restored = await BetterXCloud.shared.reinstall()
                            installing = false
                        }
                    }
                } message: { Text("This clears legacy site preferences and patch data at the next legacy launch.") }
            if let restored {
                Hint(restored ? "Restored. Changes apply on your next legacy launch." : "Couldn’t reinstall. End any active stream and try again.")
            } else {
                Hint(BetterXCloud.shared.bundled ? "Verified copy bundled with Arcveil." : "Restore the installed script if the legacy menu stops opening.")
            }
        }
        }
    }
}

private struct NativeHUDToggle: View {
    @ObservedObject private var prefs = NativePreferences.shared
    var body: some View { Toggle("Show stream statistics", isOn: $prefs.options.hud) }
}

private struct PicturePreferences: View {
    @ObservedObject private var prefs = NativePreferences.shared
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var stream: StreamCoordinator

    var body: some View {
        if XboxAuth.shared.usesNative {
            OptionGroup("Native picture") {
                Toggle("Prefer H.265 when offered", isOn: $settings.preferHEVC)
                Level("Sharpness", $prefs.options.sharpness, 0...10, zero: "Off")
                Level("Brightness", $prefs.options.brightness, 50...150, step: 5, unit: "%")
                Level("Saturation", $prefs.options.saturation, 50...150, step: 5, unit: "%")
                Level("Contrast", $prefs.options.contrast, 50...150, step: 5, unit: "%")
                NativeVideoCheckButton()
            }
        } else {
        OptionGroup("Enhancements") {
            Toggle("Arcveil enhancements", isOn: $settings.enhancerEnabled)
            if settings.enhancerEnabled {
                Toggle("Prefer H.265 when offered", isOn: $settings.preferHEVC)
                Hint("Xbox chooses the codec at launch. Check decoder efficiency in the player’s enhancements panel.")
                if !stream.offeredCodecs.isEmpty { Hint("Server offered \(stream.offeredCodecs)") }
                if !stream.codecOutcome.isEmpty { Hint(stream.codecOutcome) }
            }
        }
        if settings.enhancerEnabled {
            OptionGroup("Adjustments") {
                Level("Sharpness", $settings.sharpness, 0...5, zero: "Off")
                Level("Brightness", $settings.brightness, 50...150, step: 5, unit: "%")
                Level("Saturation", $settings.saturation, 50...150, step: 5, unit: "%")
                Level("Contrast", $settings.contrast, 50...150, step: 5, unit: "%")
            }
        }
        }
    }
}

private struct ConnectionLabel: View {
    @ObservedObject private var connection = Connectivity.shared
    @EnvironmentObject private var settings: AppSettings
    var body: some View {
        LabeledContent("Current connection", value: connection.link.title)
        if settings.isLimitedByConnection { Hint("The mobile data limit applies to your next launch.") }
    }
}

private struct ConnectionPreferences: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var network = NetworkCheck.shared
    var body: some View {
        OptionGroup("Servers") {
            Choice("Stream region", $settings.region, title: \.title)
            Toggle("Choose server before play", isOn: $settings.pickServerBeforePlay)
            Toggle("Rejoin dropped sessions", isOn: $settings.autoReconnect)
        }
        OptionGroup("Network checks") {
            ConnectionLabel()
            Toggle("Check before launch", isOn: $settings.preflightCheck)
            Toggle("Warn when quality is at risk", isOn: $settings.adaptiveQuality)
            if let result = network.latest {
                Hint(result.detail)
                Text(result.verdict).font(.footnote.bold())
            }
            Button(network.isChecking ? "Checking…" : "Test connection") {
                Task { _ = await network.measure() }
            }.buttonStyle(.bordered).disabled(network.isChecking)
        }
    }
}

private struct TouchPreferences: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var stream: StreamCoordinator

    var body: some View {
        OptionGroup("On-screen pad") {
            Choice("Show controls", $settings.touchControls, title: \.title)
            if settings.touchControls != .hidden {
                Toggle("Hide when a controller connects", isOn: $settings.touchAutoOffWithController)
            }
            switch settings.touchControls {
            case .hidden: Hint("Use a physical controller to play.")
            case .whenOffered: Hint(XboxAuth.shared.usesNative ? "Arcveil displays the touch pad when Xbox reports touch support." : "Xbox shows its layout for supported games.")
            case .everyGame:
                Hint(XboxAuth.shared.usesNative ? "Use the stream menu to edit the pad for each orientation." : "The standard player opens Arcveil’s pad automatically. Better xCloud uses its own layouts.")
                if !stream.touchInputOutcome.isEmpty { Hint(stream.touchInputOutcome) }
            }
        }
    }
}

private struct RumblePreferences: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var rumble: ControllerRumble
    @State private var copied = false

    var body: some View {
        OptionGroup("Output") {
            LabeledContent("Device", value: rumble.controllerName ?? "No controller connected")
            LabeledContent("Output", value: rumble.path.title)
            Hint(rumble.diagnosis)
            Toggle("Rumble", isOn: $settings.rumbleEnabled)
            if settings.rumbleEnabled {
                Toggle("Use phone vibration as fallback", isOn: $settings.phoneRumbleFallback)
                LabeledContent("Intensity", value: String(format: "%.1f×", settings.rumbleIntensity))
                Slider(value: $settings.rumbleIntensity, in: 0.5...2.5, step: 0.1)
                    .accessibilityLabel("Rumble intensity")
                    .accessibilityValue(String(format: "%.1f times", settings.rumbleIntensity))
            }
        }
        if settings.rumbleEnabled {
            OptionGroup("Test") {
                switch rumble.testPhase {
                case .waitingForTrigger:
                    Hint("Pull RT on the controller you want to test.")
                    Button("Cancel") { rumble.cancelTest() }
                case .playing: ProgressView("Testing…")
                case .finished(let message):
                    Hint(message)
                    Button("Test again") { rumble.beginGuidedTest() }
                case .idle:
                    Button("Test rumble") { rumble.beginGuidedTest() }
                }
                Button(copied ? "Report copied" : "Copy controller report") {
                    UIPasteboard.general.string = rumble.report
                    copied = true
                }
            }.buttonStyle(.bordered)
            .onDisappear { rumble.cancelTest() }
        }
    }
}

private struct CatalogPreferences: View {
    @EnvironmentObject private var catalog: Catalog
    @EnvironmentObject private var settings: AppSettings
    var body: some View {
        OptionGroup("Xbox catalog") {
            Choice("Region", $settings.catalogRegion, title: \.title)
            Hint(settings.catalogRegion.detail)
            LabeledContent("Games", value: "\(catalog.games.count)")
            if let date = catalog.updatedAt {
                LabeledContent("Refreshed") { Text(date, style: .relative) }
            }
            if let error = catalog.errorMessage { Hint(error) }
            Button(catalog.isLoading ? "Refreshing…" : "Refresh catalog") {
                Task { await catalog.refresh() }
            }.buttonStyle(.bordered).disabled(catalog.isLoading)
        }
    }
}

private struct StoragePreferences: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var bytes: Int?
    @State private var activity = false
    @State private var recents = false
    @State private var clearing = false
    var body: some View {
        OptionGroup("Artwork") {
            LabeledContent("Cached images", value: bytes.map { Format.bytes($0) } ?? "Measuring…")
            Button("Clear artwork cache") {
                clearing = true
                Task {
                    await PosterCache.shared.clear()
                    bytes = await PosterCache.shared.diskUsage()
                    clearing = false
                }
            }.buttonStyle(.bordered).disabled(clearing)
        }.task { bytes = await PosterCache.shared.diskUsage() }
        OptionGroup("History") {
            Button("Clear recently played", role: .destructive) { recents = true }
                .confirmationDialog("Clear recently played?", isPresented: $recents, titleVisibility: .visible) {
                    Button("Clear recently played", role: .destructive) { library.clearRecents() }
                } message: { Text("Your activity and saved games stay on this device.") }
            Button("Clear activity log", role: .destructive) { activity = true }
                .confirmationDialog("Clear activity history?", isPresented: $activity, titleVisibility: .visible) {
                    Button("Clear activity log", role: .destructive) { library.clearActivity() }
                } message: { Text("This permanently deletes play sessions and Insights history. Recently played and saved games stay.") }
        }.buttonStyle(.bordered)
    }
}

private struct AboutPreferences: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var diagnostics = false
    @State private var crash: String?
    var body: some View {
        OptionGroup("Arcveil") {
            LabeledContent("Version", value: AppInfo.versionLine)
            LabeledContent("Build", value: "\(AppInfo.channel) · \(AppInfo.commit)")
            LabeledContent("Device", value: AppInfo.deviceLine)
        }
        OptionGroup("Troubleshooting") {
            Toggle("Keep a log", isOn: $settings.loggingEnabled)
            Hint("Turning this off clears the existing log and stops recording new entries.")
            if let crash { Hint("The last session ended in \(crash). View the report in Diagnostics.") }
            Button("Diagnostics") { diagnostics = true }.buttonStyle(.bordered)
        }
        .onAppear { crash = CrashReporter.pendingSummary }
        .sheet(isPresented: $diagnostics, onDismiss: { crash = CrashReporter.pendingSummary }) {
            DiagnosticsView()
        }
    }
}

/// The log, with everything needed to explain a failure to someone else.
struct DiagnosticsView: View {
    @EnvironmentObject private var auth: XboxAuth
    @EnvironmentObject private var rumble: ControllerRumble
    @StateObject private var log = AppLog.shared
    @StateObject private var network = NetworkCheck.shared
    @StateObject private var stream = StreamCoordinator.shared
    @Environment(\.dismiss) private var dismiss
    @State private var crashReport: String?
    @State private var crashSummary: String?

    var body: some View {
        NavigationStack {
            List {
                if let crashReport {
                    Section("Last crash") {
                        Text(crashSummary ?? "The previous run ended unexpectedly")
                            .font(.subheadline.weight(.semibold))
                        Text(crashReport)
                            .font(.caption2.monospaced())
                            .textSelection(.enabled)
                            .lineLimit(16)
                        ShareLink(item: crashReport) {
                            Label("Share the report", systemImage: "square.and.arrow.up")
                        }
                        Button("Discard", role: .destructive) {
                            CrashReporter.clearPending()
                            self.crashReport = nil
                            self.crashSummary = nil
                        }
                    }
                }

                Section("Session") {
                    LabeledContent("State", value: auth.state.isSignedIn ? "Signed in" : "Signed out")
                    if let tag = auth.state.gamertag {
                        LabeledContent("Gamertag", value: tag)
                    }
                    if !auth.tokenSource.isEmpty {
                        LabeledContent("Token source", value: auth.tokenSource)
                    }
                    if !auth.tokenExpires.isEmpty {
                        LabeledContent("Token expires", value: auth.tokenExpires)
                    }
                    if let check = auth.lastCheck {
                        LabeledContent("Last check",
                                       value: check.formatted(date: .omitted, time: .standard))
                    }
                    if let error = auth.lastError {
                        LabeledContent("Last error", value: error)
                    }
                }

                Section("Log") {
                    if log.entries.isEmpty {
                        Text("Nothing logged yet.").foregroundStyle(.secondary)
                    } else {
                        ForEach(log.entries.reversed()) { entry in
                            HStack(alignment: .top, spacing: 9) {
                                Image(systemName: entry.level.symbol)
                                    .font(.caption)
                                    .foregroundStyle(color(for: entry.level))
                                    // The level is written into the line
                                    // already; read out, the symbol is a
                                    // "ladybug" or a cross.
                                    .accessibilityHidden(true)
                                Text(entry.line)
                                    .font(.caption.monospaced())
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { AuroraBackground() }
            .navigationTitle("Diagnostics")
            .task {
                crashReport = CrashReporter.pendingReport()
                crashSummary = CrashReporter.pendingSummary
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: log.exportText(context: context)) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share the log")
                }
            }
        }
    }

    /// What the app was when the log was taken. A shared log that does not
    /// say whether a controller was even connected, or what the connection
    /// measured, leaves the first two questions unanswered.
    private var context: [String] {
        var lines: [String] = []
        lines.append("Session: " + (auth.state.isSignedIn ? "signed in" : "signed out"))
        if !auth.tokenSource.isEmpty { lines.append("Token source: \(auth.tokenSource)") }
        if !auth.tokenExpires.isEmpty { lines.append("Token expires: \(auth.tokenExpires)") }
        if !stream.offeredCodecs.isEmpty { lines.append("Codecs offered: \(stream.offeredCodecs)") }
        lines.append("Controller: " + (rumble.controllerName ?? "none")
                     + (rumble.supportsHaptics ? " with haptics" : " without haptics"))
        if let reading = network.latest { lines.append("Connection: \(reading.detail)") }
        return lines
    }

    private func color(for level: AppLog.Level) -> Color {
        switch level {
        case .debug: return .secondary
        case .info: return .blue
        case .warn: return .orange
        case .error: return .red
        }
    }
}
