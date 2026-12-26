import Foundation
#if canImport(UIKit)
import Combine
#endif

struct NativeKeys: Codable, Equatable {
    var name = "Keyboard"
    var mapping = [32: 0, 69: 2, 82: 3, 67: 1, 81: 4, 70: 5, 13: 9, 9: 8,
                   87: 17, 65: 18, 83: 19, 68: 20, 1: 7, 2: 6]
    var shortcuts = [112: "Menu", 113: "Statistics", 114: "Screenshot"]
    var slot = 0
    var mouseTarget = 2
    var mouseX = 100, mouseY = 100, counterweight = 0

    static func virtualKey(_ code: String) -> Int? {
        let named = ["Mouse0":1,"Mouse1":4,"Mouse2":2,"Backspace":8,"Tab":9,"Enter":13,"Escape":27,
            "Space":32,"ArrowLeft":37,"ArrowUp":38,"ArrowRight":39,"ArrowDown":40,"ShiftLeft":160,
            "ShiftRight":161,"ControlLeft":162,"ControlRight":163,"AltLeft":164,"AltRight":165,
            "Backquote":192,"Slash":191,"Backslash":220,"Comma":188,"Period":190,"Minus":189,"Equal":187,
            "BracketLeft":219,"BracketRight":221,"Semicolon":186,"Quote":222]
        if let value = named[code] { return value }
        if code.hasPrefix("Key"), code.count == 4, let key = code.last?.asciiValue, (65...90).contains(key) { return Int(key) }
        if code.hasPrefix("Digit"), code.count == 6, let key = code.last?.asciiValue, (48...57).contains(key) { return Int(key) }
        if code.first == "F", let n = Int(code.dropFirst()), (1...12).contains(n) { return n+111 }
        return nil
    }

    func apply(_ keys: Set<Int>, motion: (Double,Double), to state: inout NativePadState) {
        guard state.slot == slot else { return }
        state.connected = true
        var axes = [Double](repeating: 0, count: 4)
        for key in keys {
            guard let button = mapping[key] else { continue }
            if state.buttons.indices.contains(button) { state.buttons[button] = 1 }
            else if (17...24).contains(button) {
                let direction = button-17
                let axis = direction / 4 * 2 + (direction % 2 == 0 ? 1 : 0)
                axes[axis] += direction % 4 < 2 ? -1 : 1
            }
        }
        for axis in axes.indices where axes[axis] != 0 { state.axes[axis] = axes[axis] }
        if mouseTarget == 1 || mouseTarget == 2 {
            for (offset, delta) in [motion.0 * Double(mouseX), motion.1 * Double(mouseY)].enumerated() where delta != 0 {
                let bias = Double(counterweight) / 100
                let value = bias + (1-bias) * min(1,abs(delta)/2500)
                state.axes[(mouseTarget-1)*2+offset] = delta < 0 ? -value : value
            }
        }
    }
}

struct NativeOptions: Codable, Equatable {
    static let buttons = ["A", "B", "X", "Y", "LB", "RB", "LT", "RT", "View", "Menu", "LS", "RS",
                          "D-pad up", "D-pad down", "D-pad left", "D-pad right", "Xbox"]
    static let actions = ["Menu", "Statistics", "Screenshot", "Volume up", "Volume down", "Mute", "Microphone", "Guide", "Video", "Keyboard"]
    static let metrics = ["Clock", "Play time", "Battery", "Ping", "Jitter", "Resolution", "FPS", "Bitrate",
                          "Decode", "Packets lost", "Frames lost", "Received", "Sent", "Codec", "Dynamic range",
                          "Displayed FPS", "Render p95", "Replaced frames"]
    var sharpness = 0, saturation = 100, contrast = 100, brightness = 100
    var cas = false, quality = false
    var aspect = "default", position = "center", fpsLimit = 0
    var gain = 100
    var hud = false, quickStats = true, hudColors = true
    var hudSize = 13, hudOpacity = 100, hudBackground = 65
    var hudPosition = "Top left"
    var stats = ["FPS", "Ping", "Bitrate", "Decode", "Frames lost", "Dynamic range"]
    var coOp = false, poll = 4, phone = "Automatic", vibration = 100
    var presetIDs = [0,0,0,0]
    var keyboard = "Automatic", cursorSensitivity = 100, scrollX = 100, scrollY = 100
    var keyPreset = 0, secondKeyPreset = -1
    var touchStyle = "Classic", customTouchStyle = "Classic"

    var picture: NativePicture {
        NativePicture(sharpness: sharpness, saturation: saturation, brightness: brightness, contrast: contrast,
                      cas: cas, quality: quality, fpsLimit: fpsLimit, aspect: aspect, position: position)
    }

    mutating func importValues(_ row: [String: Any]) {
        func number(_ key: String, _ range: ClosedRange<Int>, _ old: Int) -> Int {
            guard let v = row[key] as? Int else { return old }
            return min(range.upperBound, max(range.lowerBound, v))
        }
        sharpness = number("video.processing.sharpness", 0...10, sharpness)
        brightness = number("video.brightness", 50...150, brightness)
        contrast = number("video.contrast", 50...150, contrast)
        saturation = number("video.saturation", 50...150, saturation)
        if let v = row["video.processing"] as? String { cas = v == "cas" }
        if let v = row["video.processing.mode"] as? String { quality = v == "quality" }
        let limit = number("video.maxFps", 0...60, fpsLimit)
        fpsLimit = limit == 60 ? 0 : limit
        if let ratio = row["video.ratio"] as? String, ratio.count < 16 { aspect = ratio == "fill" ? "stretch" : ratio }
        if let value = row["video.position"] as? String, value.count < 20 { position = value }
        gain = number("audio.volume", 0...600, gain)
        hud = row["stats.showWhenPlaying"] as? Bool ?? hud
        quickStats = row["stats.quickGlance.enabled"] as? Bool ?? quickStats
        hudOpacity = number("stats.opacity.all", 10...100, hudOpacity)
        hudBackground = number("stats.opacity.background", 0...100, hudBackground)
        hudSize = number("stats.textSize", 10...30, hudSize)
        hudColors = row["stats.colors"] as? Bool ?? hudColors
        hudPosition = ["top-left":"Top left","top-center":"Top","top-right":"Top right"][row["stats.position"] as? String ?? ""] ?? hudPosition
        if let list = row["stats.items"] as? [String] {
            let ids = ["time","play","batt","ping","jit","res","fps","btr","dt","pl","fl","dl","ul"]
            stats = ids.enumerated().compactMap { list.contains($0.element) ? Self.metrics[$0.offset] : nil }
        }
        coOp = row["localCoOp.enabled"] as? Bool ?? coOp
        poll = number("controller.pollingRate", 4...60, poll)
        vibration = number("deviceVibration.intensity", 0...100, vibration)
        phone = ["auto":"Automatic","off":"Off","on":"On"][row["deviceVibration.mode"] as? String ?? ""] ?? phone
        scrollX = number("nativeMkb.scroll.sensitivityX", 0...10000, scrollX)
        scrollY = number("nativeMkb.scroll.sensitivityY", 0...10000, scrollY)
        if scrollX == 0 { scrollX = 100 }
        if scrollY == 0 { scrollY = 100 }
    }
}

struct NativeConfiguration: Codable, Equatable {
    var options = NativeOptions()
    var games: [String: NativeOptions] = [:]
    var pads = [NativePadProfile()]
    var keys = [NativeKeys()]
    var region = "default", locale = "default", profile = "default"
    var ipv6 = false, maintainResolution = false, booster = false, filters = false, microphone = false
    var gameArt = true, waitTime = true, launchAnimation = true, controllerLabel = true, compactMenu = false
    static let sections = ["saved","taste","recent","free","coop","rated","genre","mix","activity"]
    static let sectionLabels = ["My games","For you","Recent releases","Free streams","Team up","Highly rated","Genres","Wild cards","Activity"]
    var hiddenSections: [String] = []
    var gameBar = "Top right"
    var cardWait = false, highResolutionArt = false
    var imported = false

    mutating func importLegacy(_ payload: [String:Any]) {
        guard !imported else { return }
        if let global = payload["global"] as? [String:Any] {
            let language = global["stream.locale"] as? String ?? ""
            if language.range(of: #"^[a-z]{2}-[A-Z]{2}\z"#, options: .regularExpression) != nil { locale = language }
            if let name = global["server.region"] as? String, !name.isEmpty, name.count <= 64 { region = name }
            gameBar = ["bottom-left":"Bottom left","bottom-right":"Bottom right","off":"Hidden"][global["gameBar.position"] as? String ?? ""] ?? gameBar
            let styles = ["default":"Classic","muted":"Muted","white":"White"]
            options.touchStyle = styles[global["touchController.style.standard"] as? String ?? ""] ?? options.touchStyle
            options.customTouchStyle = styles[global["touchController.style.custom"] as? String ?? ""] ?? options.customTouchStyle
            cardWait = global["ui.gameCard.waitTime.show"] as? Bool ?? cardWait
            if global["mkb.enabled"] as? Bool == true { options.keyboard = "Virtual pad" }
            else { options.keyboard = ["on":"Native","off":"Off"][global["nativeMkb.mode"] as? String ?? ""] ?? options.keyboard }
            ipv6 = global["server.ipv6.prefer"] as? Bool ?? ipv6
            maintainResolution = global["stream.video.preventResolutionDrops"] as? Bool ?? maintainResolution
            booster = global["audio.volume.booster.enabled"] as? Bool ?? booster
            filters = global["screenshot.applyFilters"] as? Bool ?? filters
            gameArt = global["loadingScreen.gameArt.show"] as? Bool ?? gameArt
            waitTime = global["loadingScreen.waitTime.show"] as? Bool ?? waitTime
            controllerLabel = global["ui.controllerStatus.show"] as? Bool ?? controllerLabel
            compactMenu = global["ui.streamMenu.simplify"] as? Bool ?? compactMenu
            if let value = global["stream.video.codecProfile"] as? String, ["default","low","normal","high"].contains(value) {
                profile = value
            }
        }
        let tables = payload["presets"] as? [String:[[String:Any]]] ?? [:]
        for row in tables["controller_customizations"] ?? [] {
            guard let data = row["data"] as? [String:Any] else { continue }
            var pad = NativePadProfile(name: String((row["name"] as? String ?? "Imported").prefix(60)))
            for (key,value) in data["mapping"] as? [String:Int] ?? [:] {
                if let src = Int(key), (0...16).contains(src), (-1...16).contains(value) { pad.mapping[src] = value }
            }
            if let attrs = data["settings"] as? [String:Any] {
                func pair(_ key: String) -> (Int, Int) {
                    guard let bounds = attrs[key] as? [Int], bounds.count == 2 else { return (0,100) }
                    let lower = min(98,max(0,bounds[0]))
                    return (lower, min(100,max(lower+2,bounds[1])))
                }
                (pad.leftDeadZone, pad.leftMax) = pair("leftStickDeadzone")
                (pad.rightDeadZone, pad.rightMax) = pair("rightStickDeadzone")
                (pad.leftTriggerMin, pad.leftTriggerMax) = pair("leftTriggerRange")
                (pad.rightTriggerMin, pad.rightTriggerMax) = pair("rightTriggerRange")
                pad.vibration = min(100,max(0,attrs["vibrationIntensity"] as? Int ?? 100))
            }
            pads.append(pad)
        }
        let actions = ["bx.settings.show":"Menu","stream.menu.show":"Menu","stream.volume.inc":"Volume up",
            "stream.volume.dec":"Volume down","stream.sound.toggle":"Mute","stream.stats.toggle":"Statistics",
            "stream.video.toggle":"Video","controller.xbox.press":"Guide","mkb.toggle":"Keyboard",
            "stream.screenshot.capture":"Screenshot","stream.microphone.toggle":"Microphone"]
        func name(_ row: [String:Any]) -> String { String((row["name"] as? String ?? "Imported").prefix(60)) }
        for row in tables["controller_shortcuts"] ?? [] {
            guard let data = row["data"] as? [String:Any], let mappings = data["mapping"] as? [String:String] else { continue }
            var pad = NativePadProfile(name: name(row))
            for (key, action) in mappings {
                if let button = Int(key), (0..<16).contains(button) { pad.shortcuts[button] = actions[action] }
            }
            pads.append(pad)
        }
        var keyIDs: [Int:Int] = [:], shortcuts: [Int:[Int:String]] = [:]
        for row in tables["keyboard_shortcuts"] ?? [] {
            guard let id = row["id"] as? Int, let data = row["data"] as? [String:Any],
                  let mapping = data["mapping"] as? [String:[String:Any]] else { continue }
            var profile = NativeKeys(name: name(row))
            profile.shortcuts = [:]
            for (action, key) in mapping {
                guard let code = key["code"] as? String, let index = NativeKeys.virtualKey(code),
                      key["modifiers"] as? Int ?? 0 == 0 else { continue }
                profile.shortcuts[index] = actions[action]
            }
            shortcuts[id] = profile.shortcuts
            keys.append(profile)
        }
        for row in tables["virtual_controllers"] ?? [] {
            guard let id = row["id"] as? Int, let data = row["data"] as? [String:Any],
                  let mappings = data["mapping"] as? [String:Any] else { continue }
            var profile = NativeKeys(name: name(row))
            profile.mapping = [:]
            for (key, codes) in mappings {
                guard let raw = Int(key), let codes = codes as? [Any] else { continue }
                let target = [100:17,101:19,102:18,103:20,200:21,201:23,202:22,203:24][raw] ?? raw
                for case let label as String in codes {
                    if let key = NativeKeys.virtualKey(label), (0...24).contains(target) { profile.mapping[key] = target }
                }
            }
            if let mouse = data["mouse"] as? [String:Int] {
                profile.mouseTarget = min(2,max(0,mouse["mapTo"] ?? 2))
                profile.mouseX = min(300,max(1,mouse["sensitivityX"] ?? 100))
                profile.mouseY = min(300,max(1,mouse["sensitivityY"] ?? 100))
                profile.counterweight = min(100,max(0,mouse["deadzoneCounterweight"] ?? 0))
            }
            keyIDs[id] = keys.count
            keys.append(profile)
        }
        let base = payload["stream"] as? [String:Any] ?? [:]
        func keyConfig(_ row: [String:Any], _ player: Int, _ current: Int) -> NativeKeys? {
            let prefix = "mkb.p\(player)."
            let slot = row[prefix+"slot"] as? Int ?? (player == 1 ? 1 : 0)
            guard (1...4).contains(slot) else { return nil }
            let id = row[prefix+"preset.mappingId"] as? Int ?? -1
            let index = keyIDs[id] ?? current
            var value = keys.indices.contains(index) ? keys[index] : NativeKeys()
            value.slot = slot - 1
            if let shortcut = row["keyboardShortcuts.preset.inGameId"] as? Int, let map = shortcuts[shortcut] {
                value.shortcuts = map
            }
            return value
        }
        func index(_ value: NativeKeys?) -> Int {
            guard let value else { return -1 }
            if let existing = keys.firstIndex(of: value) { return existing }
            keys.append(value)
            return keys.count-1
        }
        options.importValues(base)
        options.keyPreset = max(0,index(keyConfig(base,1,0)))
        options.secondKeyPreset = index(keyConfig(base,2,-1))
        if let overrides = payload["games"] as? [String:[String:Any]] {
            for (id, row) in overrides where UInt64(id) != nil {
                var value = options
                value.importValues(row)
                let combined = base.merging(row) { _, new in new }
                value.keyPreset = max(0,index(keyConfig(combined,1,options.keyPreset)))
                value.secondKeyPreset = index(keyConfig(combined,2,options.secondKeyPreset))
                games["xbox:\(id)"] = value
            }
        }
        if let forced = (payload["global"] as? [String:Any])?["nativeMkb.forcedGames"] as? [String] {
            for id in forced where !id.isEmpty && id.count < 64 {
                games[id.uppercased(),default:options].keyboard = "Native"
            }
        }
        imported = true
    }
}

#if canImport(UIKit)
@MainActor
final class NativePreferences: ObservableObject {
    static let shared = NativePreferences()
    private static let key = "arcveil.native.options.1"
    @Published var config: NativeConfiguration {
        didSet {
            if let blob = try? JSONEncoder().encode(config) { UserDefaults.standard.set(blob, forKey: Self.key) }
        }
    }
    @Published private(set) var gameID = ""
    var hasOverride: Bool { config.games[gameID] != nil }
    var options: NativeOptions {
        get { config.games[gameID] ?? config.options }
        set {
            if hasOverride { config.games[gameID] = newValue }
            else { config.options = newValue }
        }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let existing = try? JSONDecoder().decode(NativeConfiguration.self, from: data) {
            config = existing
        } else {
            var initial = NativeConfiguration()
            let settings = AppSettings.shared
            initial.options.hud = settings.showStreamStats
            if settings.enhancerEnabled {
                initial.options.sharpness = settings.sharpness
                initial.options.saturation = settings.saturation
                initial.options.brightness = settings.brightness
                initial.options.contrast = settings.contrast
            }
            config = initial
        }
    }

    func select(_ id: String, xbox: String? = nil) {
        gameID = id.uppercased()
        if let xbox, let legacy = config.games["xbox:\(xbox)"] {
            config.games["xbox:\(xbox)"] = nil
            if !hasOverride { config.games[gameID] = legacy }
        }
    }
    func override(_ enabled: Bool) {
        guard !gameID.isEmpty else { return }
        config.games[gameID] = enabled ? config.options : nil
    }
    func profile(_ slot: Int) -> NativePadProfile {
        let ids = options.presetIDs
        let index = ids.indices.contains(slot) ? ids[slot] : 0
        return config.pads.indices.contains(index) ? config.pads[index] : NativePadProfile()
    }
    var secondaryKeys: NativeKeys? {
        let index = options.secondKeyPreset
        return config.keys.indices.contains(index) ? config.keys[index] : nil
    }
    var keys: NativeKeys { config.keys.indices.contains(options.keyPreset) ? config.keys[options.keyPreset] : NativeKeys() }
}
#endif
