import SwiftUI
import UIKit

/// Observe the native tab bar without replacing it or taking its delegate.
struct BetaTabTapObserver: UIViewRepresentable {
    var onTap: () -> Void

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.onTap = onTap
        return view
    }

    func updateUIView(_ view: Probe, context: Context) {
        view.onTap = onTap
    }

    static func dismantleUIView(_ view: Probe, coordinator: ()) {
        view.detach()
    }

    final class Probe: UIView, UIGestureRecognizerDelegate {
        var onTap: (() -> Void)?
        private weak var installedWindow: UIWindow?
        private lazy var recognizer: UITapGestureRecognizer = {
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
            tap.cancelsTouchesInView = false
            tap.delaysTouchesBegan = false
            tap.delaysTouchesEnded = false
            tap.delegate = self
            return tap
        }()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window !== installedWindow else { return }
            detach()
            if let window {
                window.addGestureRecognizer(recognizer)
                installedWindow = window
            }
        }

        func detach() {
            installedWindow?.removeGestureRecognizer(recognizer)
            installedWindow = nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldReceive touch: UITouch) -> Bool {
            // Ignore ordinary Settings content and all other screen taps.
            var ancestor = touch.view
            var hasSettingsLabel = false
            while let view = ancestor {
                if let label = view.accessibilityLabel?.lowercased() {
                    if label == "settings" { hasSettingsLabel = true }
                    if ["play", "library", "discover", "insights"].contains(label) { return false }
                }
                if view is UITabBar { return true }
                ancestor = view.superview
            }
            // The floating native tab UI may use a different host on newer OS builds.
            guard let window = installedWindow else { return false }
            return hasSettingsLabel && touch.location(in: window).y > window.bounds.height * 0.75
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }

        @objc private func tapped() {
            // Let native tab selection settle before counting the tap.
            DispatchQueue.main.async { [weak self] in self?.onTap?() }
        }
    }
}

struct BetaDebugMenu: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var settings: AppSettings
    @StateObject private var stream = StreamCoordinator.shared
    @StateObject private var network = NetworkCheck.shared
    @StateObject private var rumble = ControllerRumble.shared
    @StateObject private var log = AppLog.shared
    @State private var showDiagnostics = false
    @State private var confirmClear = false
    @State private var refreshing = false
    @State private var scriptVersion = BetterXCloud.shared.version ?? "Not cached"
    @State private var actionResult = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Build and device") {
                    LabeledContent("Version", value: AppInfo.versionLine)
                    LabeledContent("Channel", value: AppInfo.channel)
                    LabeledContent("Commit", value: AppInfo.commit)
                    LabeledContent("OS", value: AppInfo.deviceLine)
                    LabeledContent("Low power mode", value: ProcessInfo.processInfo.isLowPowerModeEnabled ? "On" : "Off")
                    LabeledContent("Thermal state", value: thermalState)
                }
                Section("Streaming") {
                    LabeledContent("Phase", value: String(describing: stream.phase))
                    LabeledContent("Legacy route", value: stream.usesLegacyBetterXCloud ? "Active" : "Inactive")
                    LabeledContent("Touch input", value: stream.touchInputOutcome.isEmpty ? "Not reported" : stream.touchInputOutcome)
                    LabeledContent("Codec", value: stream.codecOutcome.isEmpty ? "Not reported" : stream.codecOutcome)
                    if let stats = stream.stats {
                        LabeledContent("FPS", value: String(stats.fps))
                        LabeledContent("RTT", value: "\(stats.rttMs) ms")
                        LabeledContent("Dropped frames", value: String(stats.framesDropped))
                    }
                    Toggle("Show stream statistics", isOn: $settings.showStreamStats)
                    Toggle("Prefer legacy Better xCloud route", isOn: $settings.legacyBetterXCloud)
                }
                Section("Better xCloud") {
                    LabeledContent("Cached script", value: scriptVersion)
                    LabeledContent("Menu visible", value: stream.enhancementMenuOpen ? "Yes" : "No")
                    Button {
                        refreshing = true
                        Task {
                            let ok = await BetterXCloud.shared.refresh()
                            scriptVersion = BetterXCloud.shared.version ?? "Not cached"
                            actionResult = ok ? "Pinned script refreshed." : "Refresh failed. Check diagnostics."
                            refreshing = false
                        }
                    } label: {
                        Label(refreshing ? "Refreshing…" : "Refresh pinned script", systemImage: "arrow.clockwise")
                    }
                    .disabled(refreshing || stream.phase.isActive)
                    if !actionResult.isEmpty { Text(actionResult).font(.footnote).foregroundStyle(.secondary) }
                }
                Section("Network") {
                    Text(network.latest?.detail ?? "No measurement yet")
                        .foregroundStyle(.secondary)
                    Button {
                        Task { _ = await network.measure() }
                    } label: {
                        Label(network.isChecking ? "Measuring…" : "Run network test", systemImage: "network")
                    }
                    .disabled(network.isChecking)
                }
                Section("Controller") {
                    LabeledContent("Connected", value: rumble.controllerName ?? "None")
                    LabeledContent("Haptics", value: rumble.supportsHaptics ? "Supported" : "Unavailable")
                    Text(rumble.diagnosis).font(.footnote)
                    switch rumble.testPhase {
                    case .idle:
                        Button("Start guided rumble test") { rumble.beginGuidedTest() }
                    case .finished(let message):
                        Text(message)
                        Button("Test again") { rumble.beginGuidedTest() }
                    case .waitingForTrigger, .playing:
                        Text("Use the controller triggers to test vibration.")
                        Button("Cancel test") { rumble.cancelTest() }
                    }
                }
                Section("Logs") {
                    Toggle("Enable logging", isOn: $settings.loggingEnabled)
                    LabeledContent("Entries", value: String(log.entries.count))
                    Button("Open live diagnostics") { showDiagnostics = true }
                    ShareLink(item: log.exportText()) { Label("Export redacted log", systemImage: "square.and.arrow.up") }
                    Button("Clear logs", role: .destructive) { confirmClear = true }
                }
            }
            .navigationTitle("Beta Debug")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $showDiagnostics) { DiagnosticsView() }
            .confirmationDialog("Clear diagnostic logs?", isPresented: $confirmClear) {
                Button("Clear logs", role: .destructive) { log.clear() }
            }
        }
    }

    private var thermalState: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "Nominal"
        case .fair: return "Fair"
        case .serious: return "Serious"
        case .critical: return "Critical"
        @unknown default: return "Unknown"
        }
    }
}
