import Foundation

// Wire-format references: JarvanSun/Starfold docs/spec/streaming.md (6a72044)
// and andreencar/iGreenLight Sources/Streaming/InputPacket.swift (368b55f).
// Keep networking and UIKit out of these transformations for fixture tests.
enum NativeSDP {
    /// Only reorder actual payload types. Never synthesize an unsupported decoder.
    static func offer(_ sdp: String, preferHEVC: Bool, bitrateKbps: Int, profile: String) -> String {
        let newline = sdp.contains("\r\n") ? "\r\n" : "\n"
        var lines = sdp.components(separatedBy: newline)
        for start in lines.indices.reversed() where lines[start].hasPrefix("m=") {
            let end = lines[(start + 1)...].firstIndex { $0.hasPrefix("m=") } ?? lines.endIndex
            let scope = (start + 1)..<end
            if lines[start].hasPrefix("m=audio ") {
                for codec in lines[scope] where codec.lowercased().contains(" opus/48000/2") {
                    guard let token = codec.split(separator: " ").first, token.hasPrefix("a=rtpmap:") else { continue }
                    let prefix = "a=fmtp:" + token.dropFirst(9) + " "
                    if let idx = lines[scope].firstIndex(where: { $0.hasPrefix(prefix) }) {
                        var fields = lines[idx].dropFirst(prefix.count).split(separator: ";")
                            .map { $0.trimmingCharacters(in: .whitespaces) }
                            .filter { !$0.lowercased().hasPrefix("stereo=") }
                        fields.append("stereo=1")
                        lines[idx] = prefix + fields.joined(separator: ";")
                    }
                }
            } else if lines[start].hasPrefix("m=video ") {
                let parts = lines[start].split(separator: " ").map(String.init)
                guard parts.count > 3 else { continue }
                var rank: [String: Int] = [:]
                let match: String
                switch profile.lowercased() {
                case "high": match = "64"
                case "low", "baseline": match = "42"
                default: match = "4d"
                }
                for line in lines[scope] where line.hasPrefix("a=rtpmap:") {
                    let fields = line.dropFirst(9).split(separator: " ")
                    guard fields.count == 2 else { continue }
                    let id = String(fields[0]), name = fields[1].uppercased()
                    let fmt = lines[scope].first { $0.hasPrefix("a=fmtp:\(id) ") }?.lowercased() ?? ""
                    if name.hasPrefix("H265/") {
                        rank[id] = (preferHEVC ? 0 : 4) + (fmt.contains("profile-id=2") ? 0 : 1)
                    } else if name.hasPrefix("H264/") {
                        rank[id] = fmt.contains("profile-level-id=\(match)") ? 2 : 3
                    }
                }
                let sorted = parts.dropFirst(3).sorted { rank[$0, default: 6] < rank[$1, default: 6] }
                lines[start] = (Array(parts.prefix(3)) + sorted).joined(separator: " ")
                if bitrateKbps > 0 {
                    let cap = min(bitrateKbps, 50_000)
                    var video = lines[scope].filter { !$0.hasPrefix("b=AS:") && !$0.hasPrefix("b=TIAS:") }
                    let position = video.prefix { $0.hasPrefix("i=") || $0.hasPrefix("c=") }.count
                    video.insert(contentsOf: ["b=AS:\(cap)", "b=TIAS:\(cap * 1000)"], at: position)
                    lines.replaceSubrange(scope, with: video)
                }
            }
        }
        return lines.joined(separator: newline)
    }

    struct Candidate: Equatable {
        let sdp: String
        let mid: String
        let index: Int32
        let ipv6: Bool

        init?(_ raw: [String: Any]) {
            guard var line = raw["candidate"] as? String, line.utf8.count < 4096 else { return nil }
            line = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("a=") { line.removeFirst(2) }
            let fields = line.split(separator: " ")
            guard line.hasPrefix("candidate:"), !line.contains(where: { $0.isNewline }),
                  fields.count >= 8, fields[2].lowercased() == "udp",
                  !fields.contains("tcptype"), fields[6] == "typ" else { return nil }
            let idx = raw["sdpMLineIndex"].map { String(describing: $0) } ?? "0"
            guard let parsed = Int32(idx), (0...255).contains(parsed) else { return nil }
            sdp = line
            mid = (raw["sdpMid"] as? String) ?? String(parsed)
            index = parsed
            ipv6 = fields[4].contains(":")
        }
    }
}

private extension Data {
    mutating func little<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}

/// Xbox input v8 uses one ordered SCTP channel, sharing sequence numbers
/// between controllers, frame timing, keyboard and mouse.
struct NativeInputPacket {
    let sequence: UInt32
    let milliseconds: Double

    private func header(_ type: UInt16) -> Data {
        var result = Data(capacity: 48)
        result.little(type)
        result.little(sequence)
        result.little(milliseconds.bitPattern)
        return result
    }

    var hello: Data {
        var packet = header(8)
        packet.append(0) // Touch controls are virtual gamepads.
        return packet
    }

    func gamepad(slot: Int, axes: [Double], buttons: [Double], guide: Bool) -> Data {
        var packet = header(2)
        packet.append(1)
        packet.append(UInt8(clamping: slot))
        func value(_ values: [Double], _ index: Int) -> Double {
            guard index < values.count, values[index].isFinite else { return 0 }
            return min(1, max(-1, values[index]))
        }
        // Standard Gamepad button order. Triggers have independent analogue fields.
        let bits: [UInt16] = [16, 32, 64, 128, 4096, 8192, 0, 0, 8, 4, 16384, 32768, 256, 512, 1024, 2048, 2]
        let presence: [UInt32] = [4096, 8192, 16384, 32768, 256, 512, 65536, 131072,
                                  32, 16, 64, 128, 1, 2, 4, 8, 1024]
        var mask: UInt16 = guide ? 2 : 0
        var active: UInt32 = guide ? 1024 : 0
        for i in bits.indices where value(buttons, i) > 0.5 {
            mask |= bits[i]
            active |= presence[i]
        }
        packet.little(mask)
        for i in 0..<4 {
            // Browser axes are down-positive, Xbox axes are up-positive.
            let scaled = Int16(value(axes, i) * (i % 2 == 1 ? -32767 : 32767))
            packet.little(scaled)
            if scaled != 0 { active |= 1 << (18 + i) }
        }
        for i in 6...7 {
            let trigger = UInt16(max(0, value(buttons, i)) * 65535)
            packet.little(trigger)
            if trigger != 0 { active |= presence[i] }
        }
        packet.little(active)
        packet.little(UInt32(0))
        return packet
    }

    func keyboard(code: UInt8, pressed: Bool) -> Data {
        var packet = header(64)
        packet.append(contentsOf: [1, 2, pressed ? 1 : 0, code])
        return packet
    }

    func mouse(x: Int, y: Int, buttons: Int, wheelX: Int, wheelY: Int) -> Data {
        var packet = header(32)
        packet.append(1)
        for field in [x, y, wheelX, wheelY] { packet.little(Int32(clamping: field)) }
        packet.append(UInt8(clamping: buttons))
        packet.append(1) // Relative motion
        return packet
    }

    func feedback(rtp: UInt32, presented: Double) -> Data {
        var packet = header(1)
        packet.append(1)
        packet.little(rtp)
        // Xbox timings are monotonic tenths of a millisecond. The ObjC track
        // exposes presentation time but no per-packet receive/decode events.
        let time = UInt32(clamping: Int64(max(0, presented) * 10))
        for _ in 0..<4 { packet.little(time) }
        let written = UInt32(clamping: Int64(max(0, milliseconds) * 10))
        packet.little(written)
        packet.little(written)
        return packet
    }

    struct Vibration: Equatable {
        let slot: Int
        let motors: [Double]
        let duration: Int
        let delay: Int
        let repeats: Int

        init?(_ data: Data) {
            // A server-metadata section, when present, precedes vibration.
            guard data.count >= 13, data.count <= 256 else { return nil }
            let bytes = Array(data)
            guard bytes[1] == 0, bytes[0] == 128 || bytes[0] == 144 else { return nil }
            let i = bytes[0] == 144 ? 10 : 2
            guard bytes.count >= i + 11, bytes[i] == 0, bytes[i + 1] < 4 else { return nil }
            slot = Int(bytes[i + 1])
            motors = bytes[(i + 2)...(i + 5)].map { min(1, Double($0) / 100) }
            duration = Int(bytes[i + 6]) + (Int(bytes[i + 7]) << 8)
            delay = Int(bytes[i + 8]) + (Int(bytes[i + 9]) << 8)
            repeats = Int(bytes[i + 10])
        }
    }
}
