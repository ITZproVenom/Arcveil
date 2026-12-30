import Foundation
import GameController
import Combine

/// Combines physical controllers and touch input for the native peer.
@MainActor
final class GamepadBridge: ObservableObject {
    static let shared = GamepadBridge()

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
        let automatic = useTouch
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

    private init() {}

    func attach() { nativeInput?.start() }

    func detach() { nativeInput?.stop() }

    func controllerChanged() {
        if let nativeInput { nativeInput.start() }
        refreshDevices()
        let previouslyEnabled = virtualControlsEnabled
        syncTouchControls()
        // A touch mode transition already sent the new controller state.
        if virtualControlsEnabled == previouslyEnabled { refreshController() }
    }

    private func refreshController() {
        let controller = activeController
        controllerName = virtualControlsEnabled ? "Arcveil Touch" : (controller?.vendorName ?? "")
        nativeInput?.update(force: true)
    }

    /// Called when the controller's state changed.
    func inputChanged() {
        nativeInput?.update(force: false)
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

}
