import SwiftUI
import GameController

struct NativeBetaControls: View {
    @EnvironmentObject private var auth: XboxAuth
    @State private var menu = false
    @ObservedObject private var prefs = NativePreferences.shared
    @State private var importing = false
    @State private var result = ""

    var body: some View {
        Toggle("Native sign-in and playback", isOn: Binding(get: { auth.usesNative }, set: { value in
            Task { await auth.chooseNative(value) }
        })).disabled(!NativeXboxAuth.shared.isConfigured || auth.isChecking)
        if !NativeXboxAuth.shared.isConfigured {
            Text("This build needs an Arcveil Microsoft app registration to verify Xbox cloud access. You can still test the picture and controls.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        Button { menu = true } label: {
            Label("Native stream settings", systemImage: "slider.horizontal.3")
        }.sheet(isPresented: $menu) { NativeStreamMenu() }
        if !auth.usesNative && !prefs.config.imported {
            Button(importing ? "Importing…" : "Copy Better xCloud preferences") {
                importing = true
                Task {
                    result = await auth.importNativePreferences()
                    importing = false
                }
            }.disabled(importing || auth.isChecking)
        }
        if !result.isEmpty { Text(result).font(.footnote) }
        NativeVideoCheckButton()
    }
}

struct NativeStreamMenu: View {
    var session: NativeStreamSession? = nil
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var prefs = NativePreferences.shared
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var servers = CloudServers.shared
    @AppStorage("pad.opacity") private var opacity = 0.75

    var body: some View {
        TabView {
            page("Stream") { general }.tabItem { Label("Stream", systemImage: "play.rectangle") }
            page("Picture & sound") { picture }.tabItem { Label("Picture", systemImage: "display") }
            page("Controller & touch") { controllers }.tabItem { Label("Controller", systemImage: "gamecontroller") }
            page("Mouse & keyboard") { NativeKeyboardSettings() }.tabItem { Label("Keys", systemImage: "keyboard") }
            page("Statistics") { statistics }.tabItem { Label("Stats", systemImage: "chart.bar") }
        }
    }

    private func page<Content: View>(_ title: String, @ViewBuilder body: () -> Content) -> some View {
        NavigationStack {
            Form { body() }
                .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
        }
    }

    @ViewBuilder private var general: some View {
        if let session { NativeActions(session: session) }
        Section("Preferences") {
            if !prefs.gameID.isEmpty {
                Toggle("Separate settings for this game", isOn: Binding(
                    get: { prefs.hasOverride }, set: { prefs.override($0) }))
                Text("Game overrides cover picture, sound, input presets and statistics. Turning this off restores the shared values.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button("Restore neutral picture") {
                prefs.options.sharpness = 0
                prefs.options.brightness = 100
                prefs.options.saturation = 100
                prefs.options.contrast = 100
                prefs.options.aspect = "default"
                prefs.options.position = "center"
            }
        }
        Section("Next connection") {
            Picker("Server", selection: $prefs.config.region) {
                Text("Account default").tag("default")
                ForEach(servers.servers) { server in
                    Text(server.title).tag(server.name)
                }
                if prefs.config.region != "default" && !servers.servers.contains(where: { $0.name == prefs.config.region }) {
                    Text(prefs.config.region).tag(prefs.config.region)
                }
            }
            .onChange(of: prefs.config.region) { _, _ in
                if XboxAuth.shared.usesNative && session == nil { Task { await XboxAuth.shared.nativeCatalog() } }
            }
            Toggle("Choose before playing", isOn: $settings.pickServerBeforePlay)
            choice("Game language", $prefs.config.locale, ["default","ar-SA","bg-BG","cs-CZ","da-DK","de-DE","el-GR","en-AU","en-GB","en-US","es-ES","es-MX","fi-FI","fr-CA","fr-FR","he-IL","hu-HU","it-IT","ja-JP","ko-KR","nb-NO","nl-NL","pl-PL","pt-BR","pt-PT","ro-RO","ru-RU","sk-SK","sv-SE","th-TH","tr-TR","zh-CN","zh-TW"])
            Toggle("Prefer IPv6", isOn: $prefs.config.ipv6)
            Picker("Resolution", selection: $settings.quality) {
                ForEach(AppSettings.Quality.allCases) { Text($0.title).tag($0) }
            }
            NativeRange("Bitrate limit", $settings.maxBitrateMbps, 0...50, " Mbps", zero: "Auto")
            choice("H.264 profile", $prefs.config.profile, ["default","low","normal","high","high-profile"])
            Toggle("Prefer HEVC when offered", isOn: $settings.preferHEVC)
            Toggle("Re-request resolution after drops", isOn: $prefs.config.maintainResolution)
            Toggle("Automatic reconnect", isOn: $settings.autoReconnect)
            Toggle("Warn about poor quality", isOn: $settings.adaptiveQuality)
            Toggle("Limit data on cellular", isOn: $settings.limitOnCellular)
            if settings.limitOnCellular {
                NativeRange("Cellular limit", $settings.cellularBitrateMbps, 2...10, " Mbps")
            }
            Text("Xbox chooses the available codecs, resolution and dynamic range.").font(.footnote)
        }
        Section("Interface") {
            choice("Menu button", $prefs.config.gameBar, ["Top left","Top right","Bottom left","Bottom right","Hidden"])
            if prefs.config.gameBar == "Hidden" { Text("Double-tap the video to reopen the menu.").font(.footnote) }
            Toggle("Double-press View to open menu", isOn: $settings.overlayButtonEnabled)
            Toggle("Wait times on game cards", isOn: $prefs.config.cardWait)
            Toggle("Full-resolution cover art", isOn: $prefs.config.highResolutionArt)
            Toggle("Compact menu", isOn: $prefs.config.compactMenu)
            Toggle("Controller status", isOn: $prefs.config.controllerLabel)
            Toggle("Game art at launch", isOn: $prefs.config.gameArt)
            Toggle("Queue estimate", isOn: $prefs.config.waitTime)
            Toggle("Loading animation", isOn: $prefs.config.launchAnimation)
            NavigationLink("Home sections") {
                Form {
                    ForEach(NativeConfiguration.sections.indices, id: \.self) { i in
                        let key = NativeConfiguration.sections[i]
                        Toggle(NativeConfiguration.sectionLabels[i], isOn: Binding(
                            get: { !prefs.config.hiddenSections.contains(key) },
                            set: { visible in
                                prefs.config.hiddenSections.removeAll { $0 == key }
                                if !visible { prefs.config.hiddenSections.append(key) }
                            }))
                    }
                }.navigationTitle("Show on Home")
            }
        }
    }

    @ViewBuilder private var picture: some View {
        Section("Dynamic range") {
            if let session { Text(session.color) }
            Text("HDR activates on capable displays for 10-bit PQ or HLG video. SDR stays SDR.").font(.footnote)
        }
        Section("Video") {
            Picker("Sharpening", selection: $prefs.options.cas) {
                Text("Unsharp mask").tag(false)
                Text("Contrast adaptive").tag(true)
            }
            Toggle("Higher quality filtering", isOn: $prefs.options.quality)
            NativeRange("Sharpness", $prefs.options.sharpness, 0...10, "", zero: "Off")
            NativeRange("Saturation", $prefs.options.saturation, 50...150)
            NativeRange("Contrast", $prefs.options.contrast, 50...150)
            NativeRange("Brightness", $prefs.options.brightness, 50...150)
            choice("Aspect ratio", $prefs.options.aspect, ["default","fill","stretch","3:2","4:3","5:4","16:9","16:10","18:9","20:9","21:9","32:9"])
            choice("Vertical position", $prefs.options.position, ["top","top-half","center","bottom-half","bottom"])
            NativeRange("Frame limit", $prefs.options.fpsLimit, 0...60, " fps", zero: "Display rate")
            Toggle("Apply filters to screenshots", isOn: $prefs.config.filters)
        }
        Section("Audio") {
            Toggle("Allow volume boost", isOn: $prefs.config.booster)
                .onChange(of: prefs.config.booster) { _, value in
                    if !value { prefs.options.gain = min(100, prefs.options.gain) }
                }
            NativeRange("Volume", $prefs.options.gain, 0...(prefs.config.booster ? 600 : 100))
            Toggle("Start microphone with game", isOn: $prefs.config.microphone)
            Text("Voice chat requires microphone permission and a supported Xbox session.").font(.footnote)
        }
    }

    @ViewBuilder private var controllers: some View {
        Section("Gamepads") {
            Toggle("Local co-op", isOn: $prefs.options.coOp)
            NativeRange("Stick report interval", $prefs.options.poll, 4...60, " ms")
            Toggle("Invert left stick Y", isOn: $settings.invertLeftStick)
            Toggle("Invert right stick Y", isOn: $settings.invertRightStick)
            ForEach(0..<(prefs.options.coOp ? 4 : 1), id: \.self) { slot in
                NavigationLink { NativeControllerEditor(slot: slot) } label: {
                    LabeledContent("Player \(slot+1)", value: prefs.profile(slot).name)
                }
            }
        }
        Section("Vibration") {
            Toggle("Rumble", isOn: $settings.rumbleEnabled)
            choice("Device haptics", $prefs.options.phone, ["Automatic","On","Off"])
            NativeRange("Intensity", $prefs.options.vibration, 0...100)
        }
        Section("Touch") {
            Picker("Show controls", selection: $settings.touchControls) {
                ForEach(AppSettings.TouchControls.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Hide with physical controller", isOn: $settings.touchAutoOffWithController)
            Toggle("Directional buttons", isOn: $settings.stickAsButtons)
            choice("Standard layout", $prefs.options.touchStyle, ["Classic","High contrast","White","Muted"])
            choice("Edited layout", $prefs.options.customTouchStyle, ["Classic","High contrast","White","Muted"])
            LabeledContent("Opacity") { Slider(value: $opacity, in: 0.25...1, step: 0.05) }
        }
    }

    @ViewBuilder private var statistics: some View {
        Section("On-screen statistics") {
            Toggle("Show when playing", isOn: $prefs.options.hud)
            Toggle("Hold menu for a quick look", isOn: $prefs.options.quickStats)
            Toggle("Color by connection quality", isOn: $prefs.options.hudColors)
            choice("Position", $prefs.options.hudPosition, ["Top left","Top","Top right","Bottom left","Bottom","Bottom right"])
            NativeRange("Size", $prefs.options.hudSize, 10...30, " pt")
            NativeRange("Opacity", $prefs.options.hudOpacity, 10...100)
            NativeRange("Background", $prefs.options.hudBackground, 0...100)
        }
        Section("Metrics") {
            ForEach(NativeOptions.metrics, id: \.self) { metric in
                Toggle(metric, isOn: Binding(get: { prefs.options.stats.contains(metric) }, set: { enabled in
                    prefs.options.stats.removeAll { $0 == metric }
                    if enabled { prefs.options.stats.append(metric) }
                }))
            }
        }
    }
}

private struct NativeActions: View {
    @ObservedObject var session: NativeStreamSession
    @ObservedObject private var stream = StreamCoordinator.shared
    @ObservedObject private var recorder = StreamRecorder.shared
    @ObservedObject private var bridge = GamepadBridge.shared
    @ObservedObject private var prefs = NativePreferences.shared
    @State private var confirm = false

    private func action(_ title: String, _ icon: String, _ command: String) -> some View {
        Button { session.menuOpen = false; session.perform(command) } label: {
            Label(title, systemImage: icon)
        }
    }

    var body: some View {
        Section {
            if !prefs.config.compactMenu {
                Text(stream.game?.title ?? "Playing").font(.headline)
                Text(session.color).font(.caption)
                if prefs.config.controllerLabel {
                    Text(GCController.current?.vendorName ?? (bridge.virtualControlsEnabled ? "Touch controls" : "No controller"))
                        .font(.caption)
                }
            }
            action("Xbox guide", "xbox.logo", "Guide")
            action(session.muted ? "Unmute" : "Mute", "speaker.wave.2", "Mute")
            action(session.micOn ? "Mute microphone" : "Use microphone", "mic", "Microphone").disabled(session.micBusy)
            action(session.hideVideo ? "Show video" : "Hide video", "video", "Video")
            action("Screenshot", "camera", "Screenshot")
            Button(recorder.isRecording ? "Save recording" : "Record screen") {
                session.menuOpen = false
                Task { let message = await recorder.toggle(); stream.show(notice: message) }
            }
            action(stream.showsStatistics ? "Hide statistics" : "Show statistics", "chart.line.uptrend.xyaxis", "Statistics")
            Button(bridge.virtualControlsEnabled ? "Hide touch controls" : "Show touch controls") {
                bridge.toggleVirtualControls()
                session.menuOpen = false
            }
            Button("Edit touch layout") {
                if !bridge.virtualControlsEnabled { bridge.toggleVirtualControls() }
                session.menuOpen = false
                session.editingPad = true
            }
            Button("Reconnect") { stream.retry() }
            if let next = LibraryStore.shared.queue.first {
                Button("Play next · \(next.title)") { stream.playNextInQueue() }
            }
            Button("Leave stream") { stream.exit() }
            Button("Quit game", role: .destructive) { confirm = true }
                .confirmationDialog("End this Xbox game session?", isPresented: $confirm) {
                    Button("Quit game", role: .destructive) { stream.quitGame() }
                }
        }
    }
}

func choice(_ title: String, _ value: Binding<String>, _ list: [String]) -> some View {
    Picker(title, selection: value) {
        ForEach(list, id: \.self) { entry in
            Text(entry == "default" ? "Default" : entry).tag(entry)
        }
    }
}

struct NativeRange: View {
    private let label: String
    @Binding private var value: Int
    private let range: ClosedRange<Int>
    private let unit: String
    private let zero: String?

    init(_ label: String, _ value: Binding<Int>, _ range: ClosedRange<Int>, _ unit: String = "%", zero: String? = nil) {
        self.label = label
        _value = value
        self.range = range
        self.unit = unit
        self.zero = zero
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                Spacer()
                Text(value == 0 ? zero ?? "0\(unit)" : "\(min(value,range.upperBound))\(unit)")
                    .foregroundStyle(.secondary).monospacedDigit()
            }
            if range.lowerBound != range.upperBound {
                Slider(value: Binding(get: { Double(max(range.lowerBound,min(range.upperBound,value))) }, set: { value = Int($0.rounded()) }),
                   in: Double(range.lowerBound)...Double(range.upperBound), step: 1)
                .accessibilityLabel(label)
            }
        }
    }
}
