import Foundation

/// One tracker per primary vertical scroll view. A page can keep its
/// scroll position in TabView while only the visible page controls the dock.
final class DockScroll {
    struct Sample: Equatable {
        let y: Int
        let height: Int
        let limit: Int

        init(offset: CGFloat, content: CGFloat, viewport: CGFloat) {
            height = Int(viewport)
            limit = max(0, Int(content - viewport))
            y = min(limit, max(0, Int(offset))) / 4 * 4
        }
    }

    enum Phase { case idle, drag, coast }
    var visible = false {
        didSet { phase = .idle }
    }
    var phase = Phase.idle {
        didSet {
            if phase != .coast {
                travel = 0
                direction = 0
            }
        }
    }
    private var travel = 0
    private var direction = 0

    func update(from old: Sample, to new: Sample, compact: Bool) -> Bool {
        guard visible else { return compact }
        if new.y == 0 {
            travel = 0
            direction = 0
            return false
        }
        guard old.height == new.height else {
            travel = 0
            direction = 0
            return compact
        }
        guard phase != .idle else { return compact }

        // Lazy stacks refine their estimated height while scrolling.
        // Count motion in the common range, excluding bounce and any
        // offset correction as rows are inserted or removed at the end.
        let end = min(old.limit, new.limit) / 4 * 4
        let delta = min(new.y, end) - min(old.y, end)
        guard delta != 0 else { return compact }
        // A flick can finish a gesture, but its rebound cannot reverse it.
        if phase == .coast, direction != 0, direction != delta.signum() { return compact }
        direction = delta.signum()
        travel = compact ? min(0, travel + delta) : max(0, travel + delta)
        guard travel >= 24 || travel <= -16 else { return compact }
        travel = 0
        return !compact
    }
}
