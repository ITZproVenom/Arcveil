import Foundation
import GameController
import Combine
import WebKit

/// Mirrors the phone's controller into the streaming page as a Gamepad API device.
///
/// Apple's WKWebView does not hand an attached controller to the web page:
/// `navigator.getGamepads()` is empty no matter what is paired. Xbox's cloud
/// client asks the page for a controller before it starts a session and keeps
/// asking while one is missing - "Controller not detected", then the "Let's
/// get ready" dialog, then a chip in the header for the whole session.
///
/// The page is therefore given a gamepad it can see, and the state of the
/// real controller is pushed into it, so the buttons and sticks the player
/// presses arrive in the game. The pad's vibration actuator is part of the
/// same object, which is how the game's rumble requests reach the controller.
@MainActor
final class GamepadBridge: ObservableObject {
    static let shared = GamepadBridge()

    /// The name of the controller the page is being shown, for the log.
    private(set) var controllerName: String = ""

    @Published private(set) var virtualControlsEnabled = false
    private var touchAxes = [Double](repeating: 0, count: 4)
    private var touchButtons = [Bool](repeating: false, count: 17)

    // Enumerate devices on lifecycle and controller notifications, never
    // on every stick sample. With multiple pads follow the one in use.
    private var controllers: [GCController] = []
    private func refreshDevices() {
        controllers = GCController.controllers().filter { $0.extendedGamepad != nil }
    }

    private var activeController: GCController? {
        if controllers.count > 1, let current = GCController.current,
           controllers.contains(where: { $0 === current }) { return current }
        return controllers.first
    }

    // Manual HUD choices last until the next game. In Every game mode the
    // standard player has a pad before Xbox checks for attached input.
    private var manualTouch: Bool?

    func beginSession() {
        refreshDevices()
        manualTouch = nil
        syncTouchControls()
    }

    func endSession() {
        manualTouch = nil
        setVirtualControls(false)
        detach()
    }

    func toggleVirtualControls() {
        manualTouch = !virtualControlsEnabled
        syncTouchControls()
    }

    func syncTouchControls() {
        let stream = StreamCoordinator.shared
        guard stream.phase.isActive else { return }
        let settings = AppSettings.shared
        let useTouch = settings.touchControls == .everyGame || (settings.touchControls == .whenOffered && nativeInput?.supportsTouch == true)
        let automatic = useTouch && !stream.usesLegacyBetterXCloud
            && !(settings.touchAutoOffWithController && activeController != nil)
        setVirtualControls(manualTouch ?? automatic)
    }

    private func setVirtualControls(_ enabled: Bool) {
        guard enabled != virtualControlsEnabled else { return }
        virtualControlsEnabled = enabled
        clearTouchInput()
        refreshController()
        AppSettings.shared.controllerPresenceChanged()
    }

    func clearTouchInput() {
        touchAxes = [Double](repeating: 0, count: 4)
        touchButtons = [Bool](repeating: false, count: 17)
        inputChanged()
    }

    func setTouchButton(_ index: Int, pressed: Bool) {
        guard virtualControlsEnabled, touchButtons.indices.contains(index) else { return }
        guard touchButtons[index] != pressed else { return }
        touchButtons[index] = pressed
        inputChanged()
    }

    func setDirections(x: CGFloat, y: CGFloat) {
        guard virtualControlsEnabled else { return }
        let next = [y < 0, y > 0, x < 0, x > 0]
        guard !touchButtons[12...15].elementsEqual(next) else { return }
        touchButtons.replaceSubrange(12...15, with: next)
        inputChanged()
    }

    func setTouchStick(_ index: Int, x: Double, y: Double) {
        guard virtualControlsEnabled, index == 0 || index == 2 else { return }
        guard touchAxes[index] != x || touchAxes[index + 1] != y else { return }
        touchAxes[index] = x
        touchAxes[index + 1] = y
        inputChanged()
    }

    private(set) var nativeInput: NativeInput?
    func attachNative(_ input: NativeInput?) {
        nativeInput?.stop()
        nativeInput = input
        if let input {
            attached = false
            updatePolling()
            refreshDevices()
            syncTouchControls()
            input.start()
        }
    }

    func nativeState(_ pad: GCExtendedGamepad?, slot: Int) -> NativePadState {
        let state = snapshot(pad, includeTouch: slot == 0)
        return NativePadState(slot: slot, connected: pad != nil || (slot == 0 && virtualControlsEnabled),
                              axes: state.axes, buttons: state.values)
    }

    private var attached = false
    private var pendingPush = false
    private var lastPayload = ""
    /// The last thing the controller was doing, so nothing is sent when
    /// nothing has moved.
    private var lastConnected = false
    private var lastAxes: [Double] = []
    private var lastButtons: [Bool] = []
    private var lastValues: [Double] = []
    /// The loop that keeps the page in step with the pad.
    private var pollTask: Task<Void, Never>?
    private let log = AppLog.shared

    private init() {}

    func attach() {
        if let nativeInput { nativeInput.start(); return }
        guard XboxWebView.Registry.shared.streamView != nil else { return }
        attached = true
        refreshDevices()
        syncTouchControls()
        push(force: true)
        updatePolling()
    }

    // Native touch sends changes directly. Only an attached physical pad
    // needs the 16 ms sampler. ControllerShortcuts observes hot-plug events
    // even when this task is asleep or absent.
    private func updatePolling() {
        guard attached, activeController != nil else {
            pollTask?.cancel()
            pollTask = nil
            return
        }
        guard pollTask == nil else { return }
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard XboxWebView.Registry.shared.streamView != nil else {
                    self?.pollTask = nil
                    return
                }
                self?.push(force: false)
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    func detach() {
        nativeInput?.stop()
        attached = false
        updatePolling()
    }

    func controllerChanged() {
        if let nativeInput { nativeInput.start() }
        refreshDevices()
        let previouslyEnabled = virtualControlsEnabled
        syncTouchControls()
        // A touch mode transition already sent the new controller state.
        if virtualControlsEnabled == previouslyEnabled { refreshController() }
    }

    private func refreshController() {
        updatePolling()
        let controller = activeController
        controllerName = virtualControlsEnabled ? "Arcveil Touch" : (controller?.vendorName ?? "")
        let present = virtualControlsEnabled || controller?.extendedGamepad != nil
        log.info("controller", present
                 ? "the page will be shown a gamepad (\(controllerName))"
                 : "the page will be shown no gamepad")

        // Tell the page right away, so the site's own controller check has
        // something to find before it asks the player to connect one.
        push(force: true)
    }

    /// Sends the current state to a newly loaded player document.
    func resendSnapshot() {
        push(force: true)
    }

    /// Called when the controller's state changed.
    func inputChanged() {
        push(force: false)
    }

    /// The current state of the pad, in the page's own terms.
    private func snapshot(_ pad: GCExtendedGamepad?, includeTouch: Bool = true) -> (axes: [Double], buttons: [Bool], values: [Double]) {
        var buttons = [Bool](repeating: false, count: 17)
        var values = [Double](repeating: 0, count: 17)
        var axes = [Double](repeating: 0, count: 4)
        func mergeTouch() {
            guard includeTouch, virtualControlsEnabled else { return }
            let settings = AppSettings.shared
            var touch = touchAxes
            if settings.invertLeftStick { touch[1] = -touch[1] }
            if settings.invertRightStick { touch[3] = -touch[3] }
            for i in axes.indices where abs(touch[i]) > abs(axes[i]) { axes[i] = touch[i] }
            for i in buttons.indices where touchButtons[i] {
                buttons[i] = true
                values[i] = 1
            }
            if settings.stickAsButtons {
                buttons[12] = buttons[12] || touchAxes[1] < -0.5
                buttons[13] = buttons[13] || touchAxes[1] > 0.5
                buttons[14] = buttons[14] || touchAxes[0] < -0.5
                buttons[15] = buttons[15] || touchAxes[0] > 0.5
            }
            for i in buttons.indices where buttons[i] && i != 6 && i != 7 { values[i] = 1 }
        }
        guard let pad else {
            mergeTouch()
            return (axes, buttons, values)
        }
        buttons[0] = pad.buttonA.isPressed
        buttons[1] = pad.buttonB.isPressed
        buttons[2] = pad.buttonX.isPressed
        buttons[3] = pad.buttonY.isPressed
        buttons[4] = pad.leftShoulder.isPressed
        buttons[5] = pad.rightShoulder.isPressed
        // The triggers are analog: the page reads their value, not just
        // whether they are down.
        buttons[6] = pad.leftTrigger.value > 0.02
        values[6] = Double(pad.leftTrigger.value)
        buttons[7] = pad.rightTrigger.value > 0.02
        values[7] = Double(pad.rightTrigger.value)
        // W3C standard mapping: Back/Select (8), Start/Menu (9).
        buttons[8] = pad.buttonOptions?.isPressed ?? false
        buttons[9] = pad.buttonMenu.isPressed
        buttons[10] = pad.leftThumbstickButton?.isPressed ?? false
        buttons[11] = pad.rightThumbstickButton?.isPressed ?? false
        buttons[12] = pad.dpad.up.isPressed
        buttons[13] = pad.dpad.down.isPressed
        buttons[14] = pad.dpad.left.isPressed
        buttons[15] = pad.dpad.right.isPressed
        buttons[16] = pad.buttonHome?.isPressed ?? false
        axes[0] = Double(pad.leftThumbstick.xAxis.value)
        // The two systems disagree about which way is up. Apple's stick
        // reports up as positive; the Gamepad API reports it as negative,
        // because its Y axis points the way the screen does. Copying the
        // value straight through turned every push up into a push down.
        //
        // Which way a particular game wants is not something the app can
        // know, so the player decides: the setting turns either stick the
        // other way round.
        let settings = AppSettings.shared
        axes[1] = (settings.invertLeftStick ? 1 : -1) * Double(pad.leftThumbstick.yAxis.value)
        axes[2] = Double(pad.rightThumbstick.xAxis.value)
        axes[3] = (settings.invertRightStick ? 1 : -1) * Double(pad.rightThumbstick.yAxis.value)

        // Some games read the direction pad and the stick separately, and
        // some only read one of them. Sending the stick as the direction
        // pad as well means a push moves the character whichever of the two
        // the game happens to read.
        if settings.stickAsButtons {
            // Apple's stick reports up as positive, so the direction is
            // taken from the value before it is turned round for the
            // browser: up is above the middle, down is below it.
            let leftX = Double(pad.leftThumbstick.xAxis.value)
            let leftY = Double(pad.leftThumbstick.yAxis.value)
            let threshold = 0.5
            buttons[12] = buttons[12] || leftY > threshold    // up
            buttons[13] = buttons[13] || leftY < -threshold   // down
            buttons[14] = buttons[14] || leftX < -threshold   // left
            buttons[15] = buttons[15] || leftX > threshold    // right
            // The right stick usually aims, and aiming is not a direction,
            // so it is left alone.
        }
        for index in buttons.indices where index != 6 && index != 7 {
            values[index] = buttons[index] ? 1 : 0
        }
        mergeTouch()
        return (axes, buttons, values)
    }

    private func push(force: Bool) {
        if let nativeInput { nativeInput.update(force: force); return }
        guard let page = XboxWebView.Registry.shared.streamView else { return }
        if pendingPush, !force { return }
        pendingPush = true
        defer { pendingPush = false }

        let pad = activeController?.extendedGamepad
        let connected = virtualControlsEnabled || pad != nil
        let state = snapshot(pad)
        if !force, connected == lastConnected, state.axes == lastAxes,
           state.buttons == lastButtons, state.values == lastValues {
            return
        }
        lastConnected = connected
        lastAxes = state.axes
        lastButtons = state.buttons
        lastValues = state.values

        let payload: [String: Any] = [
            "connected": connected,
            "axes": state.axes,
            "buttons": state.buttons.map { $0 ? 1 : 0 },
            "values": state.values
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        guard force || json != lastPayload else { return }
        lastPayload = json

        // Input is fire-and-forget. Skip a result callback on the main
        // thread for every stick movement. New pages request a fresh snapshot.
        page.evaluateJavaScript("window.__gsGamepad && window.__gsGamepad(\(json));", completionHandler: nil)
    }
}
