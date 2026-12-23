import Foundation

/// Geometry and arbitration shared by horizontal selection bars. Coordinates are physical,
/// so callers supply item frames in their displayed order, including in right-to-left layouts.
enum BarSlide {
    /// The item nearest the finger. `x` is held inside the bar, so gaps and the margins around the bar
    /// pick a neighbour, never an item scrolled out of view.
    static func item(at x: Double, width: Double, frames: [ClosedRange<Double>]) -> Int? {
        guard x.isFinite, width > 0 else { return nil }
        let x = min(max(x, 0), width)
        func distance(_ frame: ClosedRange<Double>) -> Double { max(frame.lowerBound - x, x - frame.upperBound, 0) }
        return frames.indices.filter { frames[$0].upperBound > 0 && frames[$0].lowerBound < width }
            .min { distance(frames[$0]) < distance(frames[$1]) }
    }

    static func activates(dx: Double, dy: Double) -> Bool {
        abs(dx) >= 8 && abs(dx) > abs(dy)
    }

    /// -1 or 1 near or past the left or right end of the bar, else 0.
    static func edge(at x: Double, width: Double) -> Int {
        guard x.isFinite, width > 0 else { return 0 }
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
