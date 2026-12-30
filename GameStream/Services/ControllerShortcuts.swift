import Foundation
import GameController

/// A double press of View opens the native menu. Leave the same button
/// available to the game and the rumble test.
@MainActor
final class ControllerShortcuts {
    static let shared = ControllerShortcuts()

    private var observers: [NSObjectProtocol] = []
    private var started = false
    /// Two presses inside this window, so a single View press still belongs
    /// to the game.
    private static let doubleWindow: TimeInterval = 0.45
    private var lastPress: Date?

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .GCControllerDidConnect,
                                           object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ControllerShortcuts.shared.presenceChanged() }
        })
        observers.append(center.addObserver(forName: .GCControllerDidDisconnect,
                                           object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ControllerShortcuts.shared.presenceChanged() }
        })
        install()
    }

    func settingsChanged() { install() }

    /// Whether a pad is attached right now.
    var hasController: Bool { GCController.controllers().contains { $0.extendedGamepad != nil } }

    /// A pad appeared or went away: claim or release the View button, and tell
    /// Settings so the on-screen controls can get out of the way.
    func presenceChanged() {
        install()
        GamepadBridge.shared.controllerChanged()
        AppLog.shared.info("controller", hasController
                           ? "a controller is attached"
                           : "no controller is attached")
        AppSettings.shared.controllerPresenceChanged()
    }

    private func install() {
        let enabled = AppSettings.shared.overlayButtonEnabled
        for controller in GCController.controllers() {
            guard let pad = controller.extendedGamepad else { continue }
            guard enabled else {
                pad.buttonOptions?.pressedChangedHandler = nil
                continue
            }
            pad.buttonOptions?.pressedChangedHandler = { [weak self] _, _, pressed in
                guard pressed else { return }
                Task { @MainActor [weak self] in
                    self?.pressed()
                }
            }
        }
        if enabled {
            AppLog.shared.debug("controller", "the View button will open the overlay")
        }
    }

    private func pressed() {
        guard StreamCoordinator.shared.phase == .playing else { return }
        let now = Date()
        if let last = lastPress, now.timeIntervalSince(last) <= Self.doubleWindow {
            lastPress = nil
            AppLog.shared.info("controller", "the View button opened the overlay")
            StreamCoordinator.shared.requestOverlay()
            return
        }
        lastPress = now
    }
}
