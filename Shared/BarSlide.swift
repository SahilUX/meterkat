import Foundation

/// Geometry and arbitration shared by horizontal selection bars. Coordinates are physical,
/// so callers supply item frames in their displayed order, including in right-to-left layouts.
enum BarSlide {
    static func item(at x: Double, frames: [ClosedRange<Double>]) -> Int? {
        guard x.isFinite else { return nil }
        return frames.firstIndex { $0.contains(x) }
    }

    static func activates(overflow: Bool, held: Double, dx: Double, dy: Double) -> Bool {
        abs(dx) >= 8 && abs(dx) > abs(dy) && (!overflow || held >= 0.35)
    }

    static func edge(at x: Double, width: Double, active: Bool) -> Int {
        guard active, width > 0, x >= 0, x <= width else { return 0 }
        let margin = min(32, width / 4)
        return x < margin ? -1 : (x > width - margin ? 1 : 0)
    }

    static func nextItem(current: Int, count: Int, physicalEdge: Int, rightToLeft: Bool) -> Int {
        guard count > 0 else { return 0 }
        let step = rightToLeft ? -physicalEdge : physicalEdge
        return min(max(current + step, 0), count - 1)
    }

    static func cancelled(y: Double, height: Double) -> Bool { y < -24 || y > height + 24 }
}
