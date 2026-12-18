import Foundation

/// Short original motifs. Mono PCM, no files, network, timer or persistent engine.
enum MenuCue: Int, CaseIterable, Sendable {
    case opening, panel, change, connecting, tab

    private var length: Double {
        switch self {
        case .opening: 1.65
        case .panel: 0.21
        case .tab: 0.28
        case .change: 0.68
        case .connecting: 0.32
        }
    }

    func render(_ theme: MenuTheme) -> Data {
        let root: Double
        let intervals: [Double]
        let overtone: Double
        switch theme {
        case .nier: (root, intervals, overtone) = (293.66, [1, 1.5, 2.2449, 2.9966], 2.71)
        case .spider: (root, intervals, overtone) = (146.83, [1, 2, 2.3784, 1.4983], 3)
        case .reload: (root, intervals, overtone) = (261.63, [1, 1.2599, 1.4983, 2.2449], 2)
        case .persona5: (root, intervals, overtone) = (196, [1, 1.1892, 1.7818, 2], 4)
        case .classic: (root, intervals, overtone) = (220, [1, 1.5, 2, 2.5198], 2)
        }
        let rate = 24000
        let frames = Int(length * Double(rate))
        let voices = self == .opening ? 4 : (self == .change || self == .tab) ? 3 : 2
        var samples = [Double](repeating: 0, count: frames)
        for i in 0..<voices {
            let start = Int(Double(frames) * Double(i) * (self == .opening ? 0.135 : 0.2))
            let note = self == .tab ? [0, 2, 3][i] : i
            let hz = root * intervals[note] * (self == .panel ? 1.5 : self == .tab ? 1.25 : 1)
            let bend = theme == .spider ? 0.28 : theme == .persona5 ? -0.14 : 0.015
            let span = Double(frames - start - 1) / Double(rate)
            for n in start..<frames {
                let t = Double(n - start) / Double(rate)
                let phase = 2 * Double.pi * hz * (t + bend * t * exp(-28 * t))
                let envelope = min(t * 95, 1) * exp(-4.1 * t / span) * min(1, (span - t) * 60)
                let tone = sin(phase) + 0.19 * sin(phase * overtone) * exp(-10 * t)
                samples[n] += tone * envelope
            }
        }
        var bytes = Data()
        func number<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) }
        }
        bytes.append(contentsOf: "RIFF".utf8)
        number(UInt32(36 + frames * 2))
        bytes.append(contentsOf: "WAVEfmt ".utf8)
        number(UInt32(16)); number(UInt16(1)); number(UInt16(1))
        number(UInt32(rate)); number(UInt32(rate * 2)); number(UInt16(2)); number(UInt16(16))
        bytes.append(contentsOf: "data".utf8)
        number(UInt32(frames * 2))
        // Match the five instruments at a common peak, leaving 3 dB headroom.
        let peak = samples.reduce(0.0) { max($0, abs($1)) }
        let scale = 23000 / max(peak, 0.001)
        for sample in samples { number(Int16(clamping: Int(sample * scale))) }
        return bytes
    }
}
