import SwiftUI

struct NativeControllerEditor: View {
    let slot: Int
    @ObservedObject private var prefs = NativePreferences.shared
    private var selected: Int { prefs.options.presetIDs[slot] }
    private var pad: Binding<NativePadProfile> { $prefs.config.pads[selected] }

    var body: some View {
        Form {
            Section("Preset") {
                Picker("Use", selection: $prefs.options.presetIDs[slot]) {
                    ForEach(prefs.config.pads.indices, id: \.self) { i in
                        Text(prefs.config.pads[i].name).tag(i)
                    }
                }
                Button("Duplicate for this player") {
                    var copy = pad.wrappedValue
                    copy.name = "Controller \(prefs.config.pads.count+1)"
                    prefs.config.pads.append(copy)
                    prefs.options.presetIDs[slot] = prefs.config.pads.count-1
                }
                TextField("Preset name", text: pad.name)
                NativeRange("Rumble strength", pad.vibration, 0...100)
            }
            Section("Sticks") {
                NativeRange("Left dead zone", pad.leftDeadZone, 0...(pad.leftMax.wrappedValue-1))
                NativeRange("Left maximum", pad.leftMax, (pad.leftDeadZone.wrappedValue+1)...100)
                NativeRange("Right dead zone", pad.rightDeadZone, 0...(pad.rightMax.wrappedValue-1))
                NativeRange("Right maximum", pad.rightMax, (pad.rightDeadZone.wrappedValue+1)...100)
            }
            Section("Triggers") {
                NativeRange("Left threshold", pad.leftTriggerMin, 0...(pad.leftTriggerMax.wrappedValue-1))
                NativeRange("Left maximum", pad.leftTriggerMax, (pad.leftTriggerMin.wrappedValue+1)...100)
                NativeRange("Right threshold", pad.rightTriggerMin, 0...(pad.rightTriggerMax.wrappedValue-1))
                NativeRange("Right maximum", pad.rightTriggerMax, (pad.rightTriggerMin.wrappedValue+1)...100)
            }
            Section("Remap buttons") {
                ForEach(NativeOptions.buttons.indices, id: \.self) { i in
                    Picker(NativeOptions.buttons[i], selection: Binding(
                        get: { pad.wrappedValue.mapping[i] ?? i },
                        set: { pad.wrappedValue.mapping[i] = $0 }
                    )) {
                        Text("Disabled").tag(-1)
                        ForEach(NativeOptions.buttons.indices, id: \.self) { target in
                            Text(NativeOptions.buttons[target]).tag(target)
                        }
                    }
                }
            }
            Section("Hold Xbox and press") {
                ForEach(0..<16, id: \.self) { i in
                    choice(NativeOptions.buttons[i], Binding(
                        get: { pad.wrappedValue.shortcuts[i] ?? "None" },
                        set: { pad.wrappedValue.shortcuts[i] = $0 == "None" ? nil : $0 }
                    ), ["None"] + NativeOptions.actions)
                }
            }
            Button("Reset this preset", role: .destructive) { pad.wrappedValue = NativePadProfile() }
        }.navigationTitle("Player \(slot+1)")
    }
}

struct NativeKeyboardSettings: View {
    @ObservedObject private var prefs = NativePreferences.shared
    @State private var editingSecond = false
    private var selected: Binding<Int> { editingSecond ? $prefs.options.secondKeyPreset : $prefs.options.keyPreset }
    private var keys: Binding<NativeKeys> { $prefs.config.keys[max(0,selected.wrappedValue)] }
    @State private var code = 32
    private static let codes: [Int:String] = {
        var items = [1:"Left click", 2:"Right click", 4:"Middle click", 8:"Backspace", 9:"Tab", 13:"Return",
                     27:"Escape", 32:"Space", 37:"←", 38:"↑", 39:"→", 40:"↓", 160:"Left shift", 161:"Right shift",
                     162:"Left control", 163:"Right control", 164:"Left option", 165:"Right option"]
        for n in Array(48...57) + Array(65...90) { items[n] = String(UnicodeScalar(n)!) }
        for n in 112...123 { items[n] = "F\(n-111)" }
        for hid in 4...231 {
            if let k = NativeKey.virtual(hid), items[Int(k)] == nil { items[Int(k)] = "Key \(k)" }
        }
        return items
    }()
    private static let targets = NativeOptions.buttons + ["Move up","Move left","Move down","Move right","Look up","Look left","Look down","Look right"]

    var body: some View {
        Section("Input") {
            choice("Mode", $prefs.options.keyboard, ["Automatic","Off","Native","Virtual pad"])
            Text("Automatic uses mouse and keyboard for games that advertise support. Virtual pad maps keys and the mouse to a controller.")
                .font(.footnote).foregroundStyle(.secondary)
            NativeRange("Pointer speed", $prefs.options.cursorSensitivity, 10...300)
            NativeRange("Horizontal scroll", $prefs.options.scrollX, 10...300)
            NativeRange("Vertical scroll", $prefs.options.scrollY, 10...300)
        }
        Section("Key bindings") {
            Picker("Keyboard layout", selection: $editingSecond) {
                Text("Primary").tag(false)
                Text("Second player").tag(true)
            }.pickerStyle(.segmented)
            Picker("Preset", selection: selected) {
                if editingSecond { Text("Off").tag(-1) }
                ForEach(prefs.config.keys.indices, id: \.self) { i in
                    Text(prefs.config.keys[i].name).tag(i)
                }
            }
            Button(selected.wrappedValue < 0 ? "Add second player" : "Duplicate preset") {
                var copy = keys.wrappedValue
                if selected.wrappedValue < 0 {
                    copy.slot = 1
                    copy.mouseTarget = 0
                    copy.mapping = [38:17,37:18,40:19,39:20,75:0,76:1,73:2,79:3]
                }
                copy.name = "Keyboard \(prefs.config.keys.count+1)"
                prefs.config.keys.append(copy)
                selected.wrappedValue = prefs.config.keys.count-1
            }
        }
        if selected.wrappedValue >= 0 { bindings }
    }

    @ViewBuilder private var bindings: some View {
        Section("Virtual pad") {
            TextField("Name", text: keys.name)
            Picker("Virtual player", selection: keys.slot) {
                ForEach(0..<4, id: \.self) { Text("Player \($0+1)").tag($0) }
            }
            Picker("Mouse movement", selection: keys.mouseTarget) {
                Text("Off").tag(0)
                Text("Left stick").tag(1)
                Text("Right stick").tag(2)
            }
            if keys.wrappedValue.mouseTarget != 0 {
                NativeRange("Horizontal speed", keys.mouseX, 1...300)
                NativeRange("Vertical speed", keys.mouseY, 1...300)
                NativeRange("Dead zone compensation", keys.counterweight, 0...100)
            }
        }
        Section("Assignments") {
            Picker("Key", selection: $code) {
                ForEach(Self.codes.keys.sorted(), id: \.self) { k in
                    Text(Self.codes[k] ?? "Key \(k)").tag(k)
                }
            }
            Picker("Virtual button", selection: Binding(
                get: { keys.wrappedValue.mapping[code] ?? -1 },
                set: { keys.wrappedValue.mapping[code] = $0 < 0 ? nil : $0 }
            )) {
                Text("Unassigned").tag(-1)
                ForEach(Self.targets.indices, id: \.self) { i in Text(Self.targets[i]).tag(i) }
            }
            if !editingSecond { choice("Shortcut", Binding(
                get: { keys.wrappedValue.shortcuts[code] ?? "None" },
                set: { keys.wrappedValue.shortcuts[code] = $0 == "None" ? nil : $0 }
            ), ["None"] + NativeOptions.actions)
            }
            Text("Shortcuts take priority over virtual buttons and game input.").font(.footnote)
            Button("Reset this preset", role: .destructive) { keys.wrappedValue = NativeKeys() }
        }
    }
}
