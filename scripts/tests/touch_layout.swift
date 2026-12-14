import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

@main struct TouchLayoutChecks {
    static func main() throws {
        typealias Pad = TouchPadLayout
        let sizes: [CGSize] = [
            .init(width: 702, height: 302), .init(width: 551, height: 263),
            .init(width: 742, height: 323), .init(width: 304, height: 458),
            .init(width: 374, height: 706), .init(width: 414, height: 770),
            .init(width: 1000, height: 688), .init(width: 772, height: 1024)
        ]
        var tested = 0
        for size in sizes {
            for zoom in stride(from: 0.8, through: 1.31, by: 0.05) {
                let pad = Pad(size: size, zoom: zoom, positions: [:])
                for (group, rect) in pad.frames {
                    precondition(CGRect(origin: .zero, size: size).insetBy(dx: -0.01, dy: -0.01).contains(rect))
                    for (second, other) in pad.frames where second != group {
                        precondition(!rect.intersects(other), "Overlap \(group) \(second) \(size)")
                    }
                }
                tested += 1
            }
        }
        let pad = Pad(size: sizes[0], zoom: 1, positions: [:])
        precondition(pad.moved(.move, by: CGSize(width: 130, height: 90)) == nil)
        let saved = pad.moved(.menu, by: CGSize(width: 0, height: -100))!
        let bytes = try JSONEncoder().encode(["menu": saved])
        let positions = try JSONDecoder().decode(Pad.Positions.self, from: bytes)
        let restored = Pad(size: sizes[0], zoom: 1, positions: positions)
        precondition(abs(restored.frames[.menu]!.midY - pad.frames[.menu]!.midY + 100) < 0.01)
        for i in -1...1 {
            for j in -1...1 {
                let p = CGPoint(x: 62 + i * 42, y: 62 + j * 42)
                precondition(Pad.direction(p) == CGPoint(x: i, y: j))
                let v = Pad.stick(p)
                let magnitude = (v.x * v.x + v.y * v.y).squareRoot()
                precondition(abs(magnitude - (i == 0 && j == 0 ? 0 : 1)) < 0.001)
            }
        }
        precondition(Pad.stick(.init(x: 65, y: 62)) == .zero)
        precondition(Pad.stick(.init(x: 84, y: 62)).x == 0.5)
        print("Touch geometry passed for \(tested) layouts, saved positions, diagonals and analog range")
    }
}
