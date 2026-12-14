import Foundation

/// Layout uses only the safe playing area below the menu. Store fractions of
/// each group's travel, so a saved position also works after a window resize.
struct TouchPadLayout {
    enum Group: String, CaseIterable {
        case leftShoulder, rightShoulder, move, aim, directions, actions, leftClick, rightClick, menu

        var size: CGSize {
            switch self {
            case .leftShoulder, .rightShoulder: CGSize(width: 118, height: 46)
            case .move, .aim, .directions: CGSize(width: 124, height: 124)
            case .actions: CGSize(width: 136, height: 136)
            case .leftClick, .rightClick: CGSize(width: 46, height: 46)
            case .menu: CGSize(width: 104, height: 46)
            }
        }
    }

    typealias Positions = [String: CGPoint]
    let size: CGSize
    let wide: Bool
    let scale: CGFloat
    private(set) var frames: [Group: CGRect] = [:]

    init(size: CGSize, zoom: Double, positions: Positions) {
        self.size = size
        wide = size.width >= size.height && size.width >= 480
        let limit = min(size.width / (wide ? 650 : 300), size.height / (wide ? 254 : 378))
        scale = max(0.01, min(limit, CGFloat(zoom)))
        let w = size.width / scale
        let h = min(size.height / scale, wide ? 346 : 392)
        let top = size.height - h * scale
        for group in Group.allCases {
            let center: CGPoint
            switch group {
            case .leftShoulder: center = CGPoint(x: 64, y: 23)
            case .rightShoulder: center = CGPoint(x: w - 68, y: 23)
            case .move: center = CGPoint(x: 64, y: wide ? h * 0.48 : 122)
            case .actions: center = CGPoint(x: w - 68, y: wide ? h * 0.49 : 122)
            case .directions: center = CGPoint(x: wide ? 194 : 73, y: wide ? h - 62 : h - 115)
            case .aim: center = CGPoint(x: wide ? w - 204 : w - 73, y: wide ? h - 62 : h - 115)
            case .leftClick: center = CGPoint(x: 58, y: h - 23)
            case .rightClick: center = CGPoint(x: w - 58, y: h - 23)
            case .menu: center = CGPoint(x: w / 2, y: h - 23)
            }
            frames[group] = CGRect(x: (center.x - group.size.width / 2) * scale,
                                   y: top + (center.y - group.size.height / 2) * scale,
                                   width: group.size.width * scale, height: group.size.height * scale)
        }
        // Apply all moves together so swapping two groups also survives a reload.
        var proposed = frames
        for group in Group.allCases {
            guard let saved = positions[group.rawValue], var rect = frames[group] else { continue }
            rect.origin = CGPoint(x: min(1, max(0, saved.x)) * (size.width - rect.width),
                                  y: min(1, max(0, saved.y)) * (size.height - rect.height))
            proposed[group] = rect
        }
        if proposed.allSatisfy({ group, frame in
            !proposed.contains { $0.key != group && $0.value.intersects(frame.insetBy(dx: -1, dy: -1)) }
        }) { frames = proposed }
    }

    func moved(_ group: Group, by translation: CGSize) -> CGPoint? {
        guard var frame = frames[group] else { return nil }
        let x = max(0, size.width - frame.width)
        let y = max(0, size.height - frame.height)
        frame.origin.x = min(x, max(0, frame.minX + translation.width))
        frame.origin.y = min(y, max(0, frame.minY + translation.height))
        guard !frames.contains(where: { $0.key != group && $0.value.intersects(frame.insetBy(dx: -1, dy: -1)) }) else { return nil }
        return CGPoint(x: frame.minX / max(1, x), y: frame.minY / max(1, y))
    }

    /// Eight sectors with a neutral center. Both axes change in one input snapshot.
    static func direction(_ point: CGPoint) -> CGPoint {
        let x = point.x - 62, y = point.y - 62
        guard x * x + y * y > 12 * 12 else { return .zero }
        return CGPoint(x: abs(x) > 0.4142 * abs(y) ? (x < 0 ? -1 : 1) : 0,
                       y: abs(y) > 0.4142 * abs(x) ? (y < 0 ? -1 : 1) : 0)
    }

    static func stick(_ point: CGPoint) -> CGPoint {
        let x = point.x - 62, y = point.y - 62
        let radius = (x * x + y * y).squareRoot()
        guard radius > 4 else { return .zero }
        let amount = min(1, (radius - 4) / 36) / radius
        return CGPoint(x: x * amount, y: y * amount)
    }
}
