import SwiftUI
import GameController

struct NativePlayerView: View {
    @EnvironmentObject private var stream: StreamCoordinator

    var body: some View {
        if let session = stream.nativeSession {
            NativeSessionView(session: session).id(ObjectIdentifier(session))
        } else {
            Color.black.ignoresSafeArea()
        }
    }
}

private struct NativeSessionView: View {
    @ObservedObject var session: NativeStreamSession
    @EnvironmentObject private var stream: StreamCoordinator
    @EnvironmentObject private var auth: XboxAuth
    @ObservedObject private var prefs = NativePreferences.shared
    @ObservedObject private var bridge = GamepadBridge.shared
    @ObservedObject private var recorder = StreamRecorder.shared
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var glance = false
    @State private var renew = false
    @State private var deviceLogin = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            // Keep drawing during negotiation. A presented frame gates .playing.
            NativeVideoSurface(renderer: session.renderer).ignoresSafeArea().allowsHitTesting(false)
            if session.hideVideo { Color.black.ignoresSafeArea() }
            if stream.phase == .playing {
                if prefs.config.gameBar == "Hidden" {
                    Color.clear.contentShape(Rectangle()).onTapGesture(count: 2) { session.menuOpen = true }
                        .accessibilityLabel("Open stream menu").accessibilityAddTraits(.isButton)
                        .accessibilityAction { session.menuOpen = true }
                }
                if bridge.virtualControlsEnabled {
                    StreamTouchControls(bridge: bridge, editing: $session.editingPad,
                                        style: prefs.options.touchStyle, editedStyle: prefs.options.customTouchStyle)
                }
                if !session.editingPad { overlay }
            } else {
                launch
            }
            if let notice = stream.notice {
                Text(notice).font(.callout).padding(12).background(.thinMaterial, in: Capsule())
                    .allowsHitTesting(false)
            }
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .fullScreenCover(isPresented: $renew, onDismiss: { stream.resumeAfterSignIn() }) {
            SignInView(route: auth.privateSession ? .privatePairing : .microsoft, recovery: true).environmentObject(auth)
        }
        .sheet(isPresented: $deviceLogin) { MicrosoftDeviceSignIn() }
        .sheet(isPresented: $session.menuOpen) {
            NativeStreamMenu(session: session).preferredColorScheme(.dark)
        }
        .confirmationDialog(session.dialog?.text ?? "Xbox", isPresented: Binding(
            get: { session.dialog != nil }, set: { if !$0 { session.dialog = nil } }
        ), titleVisibility: .visible, presenting: session.dialog) { item in
            ForEach(item.options.indices, id: \.self) { index in
                Button(item.options[index]) { session.answer(item.id, index) }
            }
        }
        .onChange(of: stream.overlayRequest) { _, _ in
            if stream.phase == .playing { session.menuOpen.toggle() }
        }
        .onChange(of: stream.phase) { _, value in
            if value != .playing { session.menuOpen = false }
        }
        .onChange(of: session.menuOpen) { _, visible in
            guard stream.nativeSession === session else { return }
            recorder.setOverlayVisible(visible)
            if visible {
                bridge.clearTouchInput()
                bridge.nativeInput?.stop(keepSlots: true)
            } else if phase == .active { bridge.nativeInput?.start() }
        }
        .onChange(of: phase) { _, value in
            if value != .active { bridge.clearTouchInput() }
            if value == .active && session.menuOpen { bridge.nativeInput?.stop(keepSlots: true) }
        }
        .onChange(of: prefs.config) { _, _ in session.apply() }
        .onChange(of: prefs.options.hud) { _, value in stream.showsStatistics = value }
        .onDisappear { recorder.setOverlayVisible(false) }
    }

    private var launch: some View {
        ZStack {
            if prefs.config.gameArt, let url = stream.game?.heroURL ?? stream.game?.posterURL {
                GeometryReader { rect in
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFill()
                            .frame(width: rect.size.width, height: rect.size.height).clipped()
                    } placeholder: { Color.black }
                }.ignoresSafeArea().opacity(0.35)
            }
            VStack(spacing: 16) {
                Text(stream.game?.title ?? "Xbox Cloud Gaming").font(.title2.bold())
                Label("Native WebRTC · Metal", systemImage: "display").font(.caption)
                if case .failed(let detail) = stream.phase {
                    Text(detail)
                    if let issue = session.consoleIssue {
                        if issue == .systemSignInRequired {
                            if let error = auth.lastError { Text(error).foregroundStyle(.orange) }
                            Button("Use Microsoft system sign-in") {
                                Task { await auth.nativeSignIn(forConsole: session) }
                            }
                            .disabled(auth.isChecking).buttonStyle(.borderedProminent)
                        }
                    } else if stream.needsSignIn {
                        if let error = auth.lastError { Text(error).foregroundStyle(.orange) }
                        Button("Reconnect Microsoft account") {
                            if auth.usesSystemSignIn { Task { await auth.nativeSignIn() } }
                            else { renew = true }
                        }
                            .disabled(auth.isChecking).buttonStyle(.borderedProminent)
                        if auth.usesSystemSignIn {
                            Button("Use a Microsoft device code") { deviceLogin = true }.disabled(auth.isChecking)
                        }
                    } else {
                        Button("Try again") { stream.retry() }.buttonStyle(.borderedProminent)
                    }
                } else {
                    if prefs.config.launchAnimation && !reduceMotion { ProgressView().tint(.white) }
                    if case .connecting(let note) = stream.phase, note.hasPrefix("Reconnecting") {
                        Text(note)
                    } else { Text(session.status) }
                    if prefs.config.waitTime, let seconds = session.queueSeconds {
                        Text("Estimated wait · \(seconds / 60)m \(seconds % 60)s").monospacedDigit()
                    }
                }
                Button("Leave stream") { stream.exit() }.buttonStyle(.bordered)
            }
            .multilineTextAlignment(.center).padding(24)
            .frame(maxWidth: 490).background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 24))
            .padding()
        }
    }

    @ViewBuilder private var overlay: some View {
        let leading = prefs.config.gameBar.hasSuffix("left")
        let bottom = prefs.config.gameBar.hasPrefix("Bottom")
        VStack {
            if bottom { Spacer() }
            HStack {
                if !leading { Spacer() }
                if recorder.isRecording { Image(systemName: "record.circle").foregroundStyle(.red) }
                if session.micOn { Image(systemName: "mic.fill") }
                if prefs.config.gameBar != "Hidden" {
                Button { session.menuOpen = true } label: {
                    Image(systemName: "ellipsis").font(.headline).frame(width: 44, height: 44)
                        .background(.black.opacity(0.56), in: Circle())
                }
                .accessibilityLabel("Stream menu")
                .onLongPressGesture(minimumDuration: 0.45, perform: {}, onPressingChanged: {
                    glance = $0 && prefs.options.quickStats
                })
                }
                if leading { Spacer() }
            }
            if !bottom { Spacer() }
        }.padding(8)
        if stream.showsStatistics || glance {
            NativeHUD(options: prefs.options, signal: session.color)
                .allowsHitTesting(false).padding(.horizontal, 58).padding(.vertical, 10)
        }
    }
}

private struct NativeHUD: View {
    let options: NativeOptions
    let signal: String
    @EnvironmentObject private var stream: StreamCoordinator
    private var position: Alignment {
        switch options.hudPosition {
        case "Top right": .topTrailing
        case "Top": .top
        case "Bottom left": .bottomLeading
        case "Bottom right": .bottomTrailing
        case "Bottom": .bottom
        default: .topLeading
        }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let sample = stream.stats ?? StreamStats()
            Text(options.stats.map { value($0, sample, context.date) }.joined(separator: "   "))
                .font(.system(size: CGFloat(options.hudSize), weight: .medium, design: .monospaced))
                .foregroundStyle(options.hudColors && stream.stats != nil ? color(sample) : Color.white)
                .padding(6).background(.black.opacity(Double(options.hudBackground)/100),
                                       in: RoundedRectangle(cornerRadius: 8))
                .opacity(Double(options.hudOpacity)/100)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: position)
        }
    }

    private func color(_ sample: StreamStats) -> Color {
        switch sample.quality {
        case .good: .mint
        case .fair: .yellow
        case .poor: .orange
        }
    }

    private func value(_ name: String, _ s: StreamStats, _ now: Date) -> String {
        switch name {
        case "Clock": return now.formatted(date: .omitted, time: .shortened)
        case "Play time": return Duration.seconds(Int(stream.elapsedTime(at: now))).formatted(.time(pattern: .minuteSecond))
        case "Battery":
            let level = UIDevice.current.batteryLevel
            return level < 0 ? "Battery —" : "\(Int(level * 100))%"
        case "Ping": return "\(s.rttMs) ms"
        case "Jitter": return "Jitter \(s.jitterMs) ms"
        case "Resolution": return s.resolution
        case "FPS": return "\(s.fps) fps"
        case "Bitrate": return String(format: "%.1f Mbps", Double(s.bitrateKbps)/1000)
        case "Decode": return "Decode \(s.decodeMs) ms"
        case "Packets lost": return "Lost \(s.packetsLost)"
        case "Frames lost": return "Dropped \(s.framesDropped)"
        case "Received": return "↓ \(s.bytesReceived/1_000_000) MB"
        case "Sent": return "↑ \(s.bytesSent/1_000_000) MB"
        case "Codec": return s.codec
        case "Displayed FPS": return "Display \(s.presentedFPS) fps"
        case "Render p95": return s.renderP95ms.map { "Render p95 \($0) ms" } ?? "Render —"
        case "Replaced frames": return "Replaced \(s.framesReplaced)"
        default: return signal
        }
    }
}
