import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

struct NativePicture: Equatable, Sendable {
    var sharpness = 0
    var saturation = 100
    var brightness = 100
    var contrast = 100
    var cas = false
    var quality = false
    var fpsLimit = 0
    var aspect = "default"
    var position = "center"

    /// Bounds of the image on screen, in drawable pixels. Overscan is clipped by Metal.
    func viewport(source: CGSize, target: CGSize) -> CGRect {
        let full = CGRect(origin: .zero, size: target)
        guard source.width > 0, source.height > 0, target.width > 0, target.height > 0,
              aspect != "stretch" else { return full }
        let ratio = aspect.split(separator: ":").compactMap { Double($0) }
        var width = source.width
        if ratio.count == 2, ratio[0] > 0, ratio[1] > 0, (0.2...5).contains(ratio[0] / ratio[1]) {
            width = source.height * CGFloat(ratio[0] / ratio[1])
        }
        let x = target.width / width, y = target.height / source.height
        let scale = aspect == "fill" || aspect == "zoom" ? max(x, y) : min(x, y)
        let size = CGSize(width: width * scale, height: source.height * scale)
        let align: CGFloat
        switch position {
        case "top": align = 0
        case "top-half": align = 0.25
        case "bottom-half": align = 0.75
        case "bottom": align = 1
        default: align = 0.5
        }
        let origin = CGPoint(x: (target.width - size.width) * 0.5, y: (target.height - size.height) * align)
        return CGRect(origin: origin, size: size)
    }
}

/// Display headroom, an HEVC SDP profile or a 10-bit buffer alone cannot identify HDR.
struct NativeVideoSignal: Equatable, Sendable {
    enum Transfer: Int, Sendable { case sdr, pq, hlg, unknown }
    let depth: Int
    let transfer: Transfer
    let primaries: String
    var hdr: Bool { transfer == .pq || transfer == .hlg }

    func useEDR(capable: Bool) -> Bool { capable && hdr && depth >= 10 }

    func label(capable: Bool) -> String {
        let source: String
        switch transfer {
        case .pq: source = "PQ"
        case .hlg: source = "HLG"
        case .sdr: source = "SDR"
        case .unknown: source = "Unspecified"
        }
        let output = useEDR(capable: capable) ? "HDR" : hdr ? "Tone-mapped SDR" : "SDR"
        return "\(depth)-bit · \(primaries) \(source) → \(output)"
    }
}

/// Retain cadence across jitter, e.g. a 50 FPS cap on a 60 FPS source.
struct NativeFramePacer {
    private var next: Double = 0
    private var previousLimit = 0

    mutating func admit(at now: Double, limit: Int) -> Bool {
        guard limit > 0 else { previousLimit = 0; return true }
        let interval = 1.0 / Double(limit)
        if previousLimit != limit || now - next > interval {
            previousLimit = limit
            next = now
        }
        guard now + 0.0005 >= next else { return false }
        next += interval
        return true
    }
}

/// Monotonic time from WebRTC handing off a decoded buffer to Metal's
/// presentation notification. It excludes network, input and decode time.
struct NativePresentationTracker {
    private var delays: [Double] = []
    private var start: Double?
    private var lastArrival: Double?
    mutating func presented(arrival: Double, display: Double) -> Bool {
        guard display >= arrival, arrival.isFinite, display.isFinite,
              arrival > (lastArrival ?? -.infinity) else { return false }
        lastArrival = arrival
        if start == nil { start = display }
        if delays.count < 512 { delays.append((display-arrival)*1000) }
        return true
    }

    mutating func report(at now: Double) -> (fps: Int, p95: Int?) {
        let elapsed = now - (start ?? now)
        guard elapsed > 0.25 else { return (0, nil) }
        defer { delays.removeAll(keepingCapacity: true); start = now }
        guard !delays.isEmpty else { return (0,nil) }
        let sorted = delays.sorted()
        let index = Int(ceil(Double(sorted.count)*0.95))-1
        return (Int((Double(delays.count)/elapsed).rounded()), Int(min(60000,sorted[index]).rounded()))
    }
}

/// libwebrtc depacketizes HEVC to Annex B. Core Media takes a configuration and
/// a sample of big-endian length-prefixed NAL units. Keep both kinds of SEI.
struct NativeHEVCFrame {
    var parameters: [Int: Data] = [:]
    var sample = Data()
    var mastering: Data?
    var light: Data?
    var hasPicture = false

    init?(_ bytes: Data) {
        guard bytes.count >= 5, bytes.count <= 32 * 1024 * 1024 else { return nil }
        sample.reserveCapacity(bytes.count)
        let valid = bytes.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            guard let base = raw.baseAddress else { return false }
            var start: Int?, zeros = 0, count = 0
            func accept(_ start: Int, _ end: Int) -> Bool {
                let size = end - start
                count += 1
                guard size >= 2, count <= 4096, raw[start] & 128 == 0, raw[start + 1] & 7 != 0 else {
                    return false
                }
                let type = Int(raw[start] >> 1)
                let ptr = base.advanced(by: start)
                if (32...34).contains(type) {
                    guard size <= 65536 else { return false }
                    parameters[type] = Data(bytes: ptr, count: size)
                } else {
                    if type < 32 { hasPicture = true }
                    if (type == 39 || type == 40) && size < 65536 {
                        readSEI(Self.unescaped(raw[(start + 2)..<end]))
                    }
                    var length = UInt32(size).bigEndian
                    withUnsafeBytes(of: &length) { sample.append(contentsOf: $0) }
                    sample.append(ptr.assumingMemoryBound(to: UInt8.self), count: size)
                }
                return true
            }
            for i in raw.indices {
                let byte = raw[i]
                if byte == 0 { zeros += 1; continue }
                if byte == 1 && zeros >= 2 {
                    if let start {
                        guard accept(start, i - zeros) else { return false }
                    } else if i != zeros { return false }
                    start = i + 1
                }
                zeros = 0
            }
            guard let start else { return false }
            return accept(start, raw.count - zeros)
        }
        if !valid { return nil }
    }

    private static func unescaped<S: Sequence>(_ bytes: S) -> [UInt8] where S.Element == UInt8 {
        var output: [UInt8] = []
        var zeros = 0
        for byte in bytes {
            if zeros >= 2 && byte == 3 {
                zeros = 0
                continue
            }
            zeros = byte == 0 ? zeros + 1 : 0
            output.append(byte)
        }
        return output
    }

    private mutating func readSEI(_ payload: [UInt8]) {
        var offset = 0
        func field() -> Int? {
            var value = 0
            while offset < payload.count {
                let byte = payload[offset]
                offset += 1
                value += Int(byte)
                if byte < 255 { return value }
            }
            return nil
        }
        while let type = field(), let length = field(), length <= payload.count - offset {
            let range = offset..<(offset + length)
            if type == 137, length == 24 { mastering = Data(payload[range]) }
            if type == 144, length == 4 { light = Data(payload[range]) }
            offset += length
        }
    }

    /// H.265 7.3.2.2.1. Read the actual bit depth instead of assuming Main10
    /// contains 10-bit video. Reject malformed parameter sets before allocation.
    static func bitDepth(sps: Data) -> Int? {
        guard sps.first.map({ $0 >> 1 == 33 }) == true else { return nil }
        let bytes = unescaped(sps.dropFirst(2))
        var bit = 0
        func read(_ count: Int) -> Int? {
            guard count <= 31, bit + count <= bytes.count * 8 else { return nil }
            var n = 0
            for _ in 0..<count {
                n = (n << 1) | Int((bytes[bit >> 3] >> (7 - (bit & 7))) & 1)
                bit += 1
            }
            return n
        }
        func expGolomb() -> Int? {
            var zeros = 0
            while let n = read(1) {
                if n == 1 { return read(zeros).map { (1 << zeros) - 1 + $0 } }
                zeros += 1
                if zeros > 30 { break }
            }
            return nil
        }
        bit += 4
        guard let layers = read(3), layers <= 6 else { return nil }
        bit += 1 + 96 // temporal nesting, then general profile_tier_level
        var layerBits = 0
        for _ in 0..<layers {
            guard let flags = read(2) else { return nil }
            if flags & 2 != 0 { layerBits += 88 }
            if flags & 1 != 0 { layerBits += 8 }
        }
        if layers > 0 { bit += (8 - layers) * 2 + layerBits }
        guard expGolomb() != nil, expGolomb() == 1, // 4:2:0 only
              let width = expGolomb(), (1...8192).contains(width),
              let height = expGolomb(), (1...4320).contains(height), let crop = read(1) else { return nil }
        if crop == 1 {
            for _ in 0..<4 { guard expGolomb() != nil else { return nil } }
        }
        guard let extra = expGolomb(), extra == 0 || extra == 2, expGolomb() == extra else { return nil }
        return 8 + extra
    }
}
