import Foundation

/// Only intentional vertical travel counts. A change in available height
/// (dock, keyboard, rotation) must never reverse the last decision.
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

    var tracking = false {
        didSet { if !tracking { travel = 0 } }
    }
    private var travel = 0

    func update(from old: Sample, to new: Sample, compact: Bool) -> Bool {
        if new.height != old.height || new.limit != old.limit {
            travel = 0
            // Short pages can fit once the dock shrinks. Keep that choice
            // until a new gesture or explicit tab selection to avoid a loop.
            return compact
        }
        if new.y == 0 {
            travel = 0
            return false
        }
        guard tracking else { return compact }
        let delta = new.y - old.y
        travel = compact ? min(0, travel + delta) : max(0, travel + delta)
        if travel >= 24 || travel <= -16 {
            travel = 0
            return !compact
        }
        return compact
    }
}
