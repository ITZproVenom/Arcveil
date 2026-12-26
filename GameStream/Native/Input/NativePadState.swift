import Foundation

struct NativePadState: Equatable {
    var slot: Int
    var connected = true
    var axes = [Double](repeating: 0, count: 4)
    var buttons = [Double](repeating: 0, count: 17)

    mutating func apply(_ preset: NativePadProfile) {
        for start in [0, 2] {
            let x = axes[start], y = axes[start+1]
            let distance = hypot(x, y)
            let dead = Double(start == 0 ? preset.leftDeadZone : preset.rightDeadZone) / 100
            let end = Double(start == 0 ? preset.leftMax : preset.rightMax) / 100
            let magnitude = min(1, max(0, distance - dead) / max(0.01, end - dead))
            if distance > 0 {
                axes[start] = x / distance * magnitude
                axes[start+1] = y / distance * magnitude
            }
        }
        for i in [6,7] {
            let a = Double(i == 6 ? preset.leftTriggerMin : preset.rightTriggerMin) / 100
            let b = Double(i == 6 ? preset.leftTriggerMax : preset.rightTriggerMax) / 100
            buttons[i] = min(1, max(0, buttons[i] - a) / max(0.01, b - a))
        }
        let original = buttons
        buttons = Array(repeating: 0, count: 17)
        for i in original.indices {
            let index = preset.mapping[i] ?? i
            if buttons.indices.contains(index) { buttons[index] = max(buttons[index], original[i]) }
        }
    }
}

struct NativePadProfile: Codable, Equatable {
    var name = "Standard"
    var mapping: [Int: Int] = [:]
    var shortcuts: [Int: String] = [:]
    var leftDeadZone = 0, rightDeadZone = 0
    var leftMax = 100, rightMax = 100
    var leftTriggerMin = 0, leftTriggerMax = 100, rightTriggerMin = 0, rightTriggerMax = 100
    var vibration = 100
}

/// Common USB HID usage → Windows virtual-key values understood by Xbox.
enum NativeKey {
    static func virtual(_ hid: Int) -> UInt8? {
        switch hid {
        case 4...29: return UInt8(65 + hid - 4)
        case 30...38: return UInt8(49 + hid - 30)
        case 58...69: return UInt8(112 + hid - 58)
        case 89...97: return UInt8(97 + hid - 89)
        default:
            let table: [Int:UInt8] = [39:48,40:13,41:27,42:8,43:9,44:32,45:189,46:187,47:219,48:221,
               49:220,51:186,52:222,53:192,54:188,55:190,56:191,57:20,73:45,74:36,75:33,76:46,
               77:35,78:34,79:39,80:37,81:40,82:38,84:111,85:106,86:109,87:107,88:13,98:96,99:110,
               224:162,225:160,226:164,227:91,228:163,229:161,230:165,231:92]
            return table[hid]
        }
    }
}
