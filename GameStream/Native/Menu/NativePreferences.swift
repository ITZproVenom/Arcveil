import Foundation
#if canImport(Combine)
import Combine
#endif

struct NativeKeys: Codable, Equatable {
    var name = "Keyboard"
    var mapping = [32: 0, 69: 2, 82: 3, 67: 1, 81: 4, 70: 5, 13: 9, 9: 8,
                   87: 17, 65: 18, 83: 19, 68: 20, 1: 7, 2: 6]
    var shortcuts = [112: "Menu", 113: "Statistics", 114: "Screenshot"]
    var slot = 0
}

struct NativeOptions: Codable, Equatable {
    static let buttons = ["A", "B", "X", "Y", "LB", "RB", "LT", "RT", "View", "Menu", "LS", "RS",
                          "D-pad up", "D-pad down", "D-pad left", "D-pad right", "Xbox"]
    static let actions = ["Menu", "Statistics", "Screenshot", "Volume up", "Volume down", "Mute", "Microphone", "Guide", "Video", "Keyboard"]
    static let metrics = ["Clock", "Play time", "Battery", "Ping", "Jitter", "Resolution", "FPS", "Bitrate",
                          "Decode", "Packets lost", "Frames lost", "Received", "Sent", "Codec", "Dynamic range"]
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
    var keyPreset = 0
    var touchStyle = "Classic"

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
        if let ratio = row["video.ratio"] as? String, ratio.count < 16 { aspect = ratio }
        if let value = row["video.position"] as? String, value.count < 20 { position = value }
        gain = number("audio.volume", 0...600, gain)
        hud = row["stats.showWhenPlaying"] as? Bool ?? hud
        quickStats = row["stats.quickGlance.enabled"] as? Bool ?? quickStats
        hudOpacity = number("stats.opacity.all", 10...100, hudOpacity)
        hudBackground = number("stats.opacity.background", 0...100, hudBackground)
        hudSize = number("stats.textSize", 10...30, hudSize)
        hudColors = row["stats.colors"] as? Bool ?? hudColors
        if let list = row["stats.items"] as? [String] {
            let ids = ["time","play","batt","ping","jit","res","fps","btr","dt","pl","fl","dl","ul"]
            stats = ids.enumerated().compactMap { list.contains($0.element) ? Self.metrics[$0.offset] : nil }
        }
        coOp = row["localCoOp.enabled"] as? Bool ?? coOp
        poll = number("controller.pollingRate", 4...60, poll)
        vibration = number("deviceVibration.intensity", 0...100, vibration)
        phone = ["auto":"Automatic","off":"Off","on":"On"][row["deviceVibration.mode"] as? String ?? ""] ?? phone
        scrollX = number("nativeMkb.scroll.sensitivityX", 10...300, scrollX)
        scrollY = number("nativeMkb.scroll.sensitivityY", 10...300, scrollY)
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
    var gameBar = "Right"
    var imported = false

    mutating func importLegacy(_ payload: [String:Any]) {
        guard !imported else { return }
        if let global = payload["global"] as? [String:Any] {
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
        if let base = payload["stream"] as? [String:Any] { options.importValues(base) }
        if let overrides = payload["games"] as? [String:[String:Any]] {
            for (id, row) in overrides where UInt64(id) != nil {
                var value = options
                value.importValues(row)
                games["xbox:\(id)"] = value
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
                    return (min(99,max(0,bounds[0])), min(100,max(1,bounds[1])))
                }
                (pad.leftDeadZone, pad.leftMax) = pair("leftStickDeadzone")
                (pad.rightDeadZone, pad.rightMax) = pair("rightStickDeadzone")
                (pad.leftTriggerMin, pad.leftTriggerMax) = pair("leftTriggerRange")
                (pad.rightTriggerMin, pad.rightTriggerMax) = pair("rightTriggerRange")
                pad.vibration = min(100,max(0,attrs["vibrationIntensity"] as? Int ?? 100))
            }
            pads.append(pad)
        }
        imported = true
    }
}

#if canImport(Combine)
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
        if let xbox, let legacy = config.games["xbox:\(xbox)"], !hasOverride { config.games[gameID] = legacy }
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
    var keys: NativeKeys { config.keys.indices.contains(options.keyPreset) ? config.keys[options.keyPreset] : NativeKeys() }
}
#endif
