import GameController
import UIKit

/// Buttons and touch go straight to the data channel. Only analogue stick
/// motion is coalesced to the selected reporting interval.
@MainActor
final class NativeInput {
    let supportsTouch: Bool
    private let supportsMouse: Bool
    private let peer: NativePeer
    private let action: (String) -> Void
    private let prefs = NativePreferences.shared
    private var devices: [GCController] = []
    private var last: [Int: NativePadState] = [:]
    private var lastButtons: [Int:[Double]] = [:]
    private var pending: Task<Void,Never>?
    private var resetMouse: Task<Void,Never>?
    private var rumble: [Int: Task<Void,Never>] = [:]
    private var lastSent = 0.0
    private var keys = Set<Int>()
    private var mouseButtons = 0
    private var mouseStick = (0.0,0.0)
    private var keyboard: GCKeyboardInput?
    private var mouse: GCMouseInput?
    private var observers: [NSObjectProtocol] = []
    private var active = false
    private var enabled = true
    private var mode: String {
        if !enabled { return "Off" }
        let selected = prefs.options.keyboard
        return selected == "Automatic" ? (supportsMouse ? "Native" : "Off") : selected
    }
    init(_ peer: NativePeer, title: NativeCloudTitle, action: @escaping (String)->Void) {
        self.peer = peer
        self.supportsTouch = title.touch
        self.supportsMouse = title.mouse
        self.action = action
    }

    func start() {
        stop(keepSlots: true)
        guard UIApplication.shared.applicationState == .active, StreamCoordinator.shared.nativeSession?.menuOpen != true else { return }
        active = true
        devices = Array(GCController.controllers().filter { $0.extendedGamepad != nil }.prefix(4))
        for device in devices {
            device.extendedGamepad?.valueChangedHandler = { [weak self] pad, input in
                let analog = input === pad.leftThumbstick || input === pad.rightThumbstick
                // Read button edges on the event queue before a short press
                // can be replaced by a release in the same run-loop turn.
                if Thread.isMainThread { MainActor.assumeIsolated { self?.changed(analog) } }
                else { Task { @MainActor in self?.changed(analog) } }
            }
        }
        for name in [Notification.Name.GCKeyboardDidConnect, .GCKeyboardDidDisconnect, .GCMouseDidConnect, .GCMouseDidDisconnect] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in if self?.active == true { self?.start() } }
            })
        }
        keyboard = GCKeyboard.coalesced?.keyboardInput
        keyboard?.keyChangedHandler = { [weak self] _, _, key, down in
            guard let code = NativeKey.virtual(Int(key.rawValue)) else { return }
            Task { @MainActor in self?.key(Int(code), down) }
        }
        mouse = GCMouse.current?.mouseInput
        mouse?.mouseMovedHandler = { [weak self] _, x, y in
            Task { @MainActor in self?.move(Double(x), -Double(y), 0, 0) }
        }
        mouse?.scroll.valueChangedHandler = { [weak self] _, x, y in
            Task { @MainActor in self?.move(0, 0, Double(x), Double(y)) }
        }
        for (i, button) in [mouse?.leftButton, mouse?.rightButton, mouse?.middleButton].enumerated() {
            button?.pressedChangedHandler = { [weak self] _, _, pressed in
                Task { @MainActor in
                    guard let self else { return }
                    if pressed { self.mouseButtons |= 1 << i } else { self.mouseButtons &= ~(1 << i) }
                    if self.mode == "Native" { self.move(0,0,0,0) }
                    else { self.key([1,2,4][i], pressed) }
                }
            }
        }
        update(force: true)
    }

    /// Opening the menu releases held input without reporting a physical
    /// disconnect. A reconnect or a real detach still withdraws each slot.
    func stop(keepSlots: Bool = false) {
        active = false
        pending?.cancel()
        pending = nil
        resetMouse?.cancel()
        for task in rumble.values { task.cancel() }
        rumble.removeAll()
        ControllerRumble.shared.stop()
        for item in observers { NotificationCenter.default.removeObserver(item) }
        observers = []
        for pad in devices { pad.extendedGamepad?.valueChangedHandler = nil }
        keyboard?.keyChangedHandler = nil
        mouse?.mouseMovedHandler = nil
        mouse?.scroll.valueChangedHandler = nil
        mouse?.leftButton.pressedChangedHandler = nil
        mouse?.rightButton?.pressedChangedHandler = nil
        mouse?.middleButton?.pressedChangedHandler = nil
        releaseKeys()
        var retained: [Int: NativePadState] = [:]
        for (slot, state) in last where state.connected {
            let neutral = NativePadState(slot: slot, connected: keepSlots)
            if state != neutral { peer.sendPad(neutral) }
            if keepSlots { retained[slot] = neutral }
        }
        last = retained
        lastButtons = [:]
        devices = []
    }

    private func releaseKeys() {
        if mode == "Native" { for code in keys { peer.key(UInt8(clamping: code), false) } }
        keys.removeAll()
        if mouseButtons != 0 { peer.mouse(0,0,0,0,0) }
        mouseButtons = 0
        mouseStick = (0,0)
    }

    func toggleKeyboard() {
        releaseKeys()
        enabled.toggle()
        update(force: true)
    }

    private func key(_ code: Int, _ down: Bool) {
        guard active else { return }
        if let command = prefs.keys.shortcuts[code] {
            if down {
                action(command)
            }
            return
        }
        guard mode != "Off" else { return }
        if down { keys.insert(code) } else { keys.remove(code) }
        if mode == "Native" { peer.key(UInt8(clamping: code), down) }
        else { update() }
    }

    private func move(_ x: Double, _ y: Double, _ h: Double, _ v: Double) {
        guard active else { return }
        let options = prefs.options, scale = Double(options.cursorSensitivity) / 100
        if mode == "Native" {
            peer.mouse(Int((x*scale).rounded()), Int((y*scale).rounded()), mouseButtons,
                       Int((h * Double(options.scrollX)/100).rounded()), Int((v * Double(options.scrollY)/100).rounded()))
        } else if mode == "Virtual pad" {
            mouseStick = (x*scale, y*scale)
            update()
            resetMouse?.cancel()
            resetMouse = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(35))
                guard !Task.isCancelled else { return }
                self?.mouseStick = (0,0)
                self?.update()
            }
        }
    }

    private func changed(_ analog: Bool) {
        guard active else { return }
        let delay = Double(prefs.options.poll) - (CACurrentMediaTime() - lastSent) * 1000
        if !analog || delay <= 0 { update(); return }
        guard pending == nil else { return }
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(ceil(delay))))
            guard !Task.isCancelled else { return }
            self?.pending = nil
            self?.update()
        }
    }

    func update(force: Bool = false) {
        guard active else { return }
        let options = prefs.options
        let count = options.coOp ? max(1,devices.count) : 1
        for i in 0..<4 {
            let physical = i < count && i < devices.count ? devices[i].extendedGamepad : nil
            var state = GamepadBridge.shared.nativeState(physical, slot: i)
            let profile = prefs.profile(i)
            let previous = lastButtons[i]
            lastButtons[i] = state.buttons
            if state.buttons[16] > 0 {
                for (key, command) in profile.shortcuts where state.buttons.indices.contains(key) && state.buttons[key] > 0 {
                    if previous?[key] == 0 { action(command) }
                    state.buttons[16] = 0
                    state.buttons[key] = 0
                }
            }
            state.apply(profile)
            if mode == "Virtual pad" {
                prefs.keys.apply(keys, motion: mouseStick, to: &state)
                prefs.secondaryKeys?.apply(keys, motion: mouseStick, to: &state)
            }
            guard force || last[i] != state else { continue }
            last[i] = state
            lastSent = CACurrentMediaTime()
            peer.sendPad(state)
        }
    }

    func vibrate(_ event: NativeInputPacket.Vibration) {
        guard active else { return }
        let slot = event.slot
        rumble[slot]?.cancel()
        rumble[slot] = Task { [weak self] in
            if event.delay > 0 { try? await Task.sleep(for: .milliseconds(event.delay)) }
            for n in 0...min(event.repeats, 8) {
                if n > 0 { try? await Task.sleep(for: .milliseconds(max(10, event.duration))) }
                guard !Task.isCancelled, let self, self.active else { return }
                let options = self.prefs.options
                let amount = Double(self.prefs.profile(slot).vibration * options.vibration) / 10000
                let pad = self.devices.indices.contains(slot) ? self.devices[slot] : nil
                ControllerRumble.shared.nativePulse(event.motors, duration: event.duration, controller: pad,
                                                     intensity: amount, phone: options.phone)
            }
        }
    }
}
