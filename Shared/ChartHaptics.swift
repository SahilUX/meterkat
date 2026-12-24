import Foundation

/// Seconds on a clock that never goes back, for measuring gaps between events in the app.
/// `ContinuousClock` rather than the system uptime: Apple wants a declared reason for that
/// one (ITMS-91053), and nothing here needs the time since boot.
enum MonotonicTime {
    private static let start = ContinuousClock.now

    static var now: TimeInterval {
        let elapsed = start.duration(to: .now).components
        return TimeInterval(elapsed.seconds) + TimeInterval(elapsed.attoseconds) / 1e18
    }
}

/// Pure selection policy. A step is a sample, landmark, or 1% of the plot width.
/// Suppressed steps are consumed too: holding still never produces a delayed tick.
struct ChartHaptics {
    enum Tick: Equatable { case selection, notable }
    private var previous: Double?
    private var lastTick: TimeInterval?
    /// The step the pointer is on, when hovering onto it ticked.
    private var hovered: Double?

    static func step(at position: Double, range: ClosedRange<Double>, samples: [Double], notable: [Double]) -> Double? {
        guard position.isFinite, range.lowerBound.isFinite, range.upperBound.isFinite,
              range.upperBound > range.lowerBound else { return nil }
        let clamped = min(max(position, range.lowerBound), range.upperBound)
        let span = range.upperBound - range.lowerBound
        let grid = range.lowerBound + ((clamped - range.lowerBound) / span * 100).rounded() / 100 * span
        return (notable + samples + [grid])
            .filter { $0.isFinite && range.contains($0) }
            .min { abs($0 - clamped) < abs($1 - clamped) }
    }

    /// `landmarks` are steps that tick as notable even when a fast drag jumps over them or arrives
    /// right after another tick.
    mutating func update(step: Double?, notable: Bool = false, landmarks: [Double] = [], time: TimeInterval) -> Tick? {
        guard let step, step.isFinite else {
            previous = nil
            return nil
        }
        let first = previous == nil
        defer { hovered = nil }
        guard previous != step else { return nil }
        let start = previous
        previous = step
        if let start, time.isFinite, landmarks.contains(where: { $0 != start && min(start, step)...max(start, step) ~= $0 }) {
            lastTick = time
            return .notable
        }
        guard !first || notable && step != hovered else { return nil }
        guard time.isFinite, lastTick.map({ time - $0 >= 1.0 / 30 }) ?? true else { return nil }
        lastTick = time
        return notable ? .notable : .selection
    }

    /// For a pointer with no button down. `from` is the step it moved from, on the graph as it is now, or nil
    /// where nothing may tick: it just came in, or the graph moved under it. A drag that starts afterwards
    /// starts fresh, except that it doesn't repeat the tick of the step it starts on.
    mutating func hover(from: Double?, to step: Double?, notable: Bool = false, landmarks: [Double] = [],
                        time: TimeInterval) -> Tick? {
        let ticked = hovered
        previous = from
        let tick = from == nil ? nil : update(step: step, notable: notable, landmarks: landmarks, time: time)
        previous = nil
        hovered = tick != nil || step == ticked ? step : nil
        return tick
    }
}

/// Tells a pointer moving over a graph from the graph moving under the pointer, as when the page scrolls.
struct GraphHover {
    /// How long a graph has to have been still. The pointer can move between two frames of a scroll.
    static let settling: TimeInterval = 0.1
    private var last: (point: CGPoint, graph: CGRect)?
    private var shifted: TimeInterval?

    /// The point it moved from; nil when it has just come in, or when it was the graph that moved. `point` is
    /// in the graph, and `graph` is the graph's frame in the window.
    mutating func moved(to point: CGPoint, graph: CGRect, time: TimeInterval) -> CGPoint? {
        let from = last
        last = (point, graph)
        guard let from else { return nil }
        if from.graph != graph { shifted = time }
        guard from.point != point, shifted.map({ time - $0 >= Self.settling }) ?? true else { return nil }
        return from.point
    }

    mutating func end() {
        last = nil
        shifted = nil
    }

    /// Whether a pointer going from one point to the other leaves the plot by its left or right side.
    static func leftBySide(from: CGPoint, to: CGPoint, plot: CGRect) -> Bool {
        let edge = to.x > plot.maxX ? plot.maxX : plot.minX
        guard plot.minX...plot.maxX ~= from.x, plot.minY...plot.maxY ~= from.y, !(plot.minX...plot.maxX ~= to.x) else { return false }
        let y = from.y + (to.y - from.y) * (edge - from.x) / (to.x - from.x)
        return plot.minY...plot.maxY ~= y
    }
}

/// How far along the plot a scrub or hover may read. Past Now there is only a
/// forecast to read, so without one the readout stops at Now instead of
/// repeating the last value at a time that hasn't happened.
enum ChartInspection {
    static func limit(nowX: Double, length: Double, hasForecast: Bool) -> Double {
        hasForecast ? length : min(nowX, length)
    }
}

/// Whether a press on a graph is a sideways drag that reads it. It stays undecided until the
/// pointer is clearly sideways of where it went down, so a press that first slips up or down still
/// reads. From then on it reads until it ends, wherever the pointer goes.
struct GraphDrag: Equatable {
    /// As far as a click may wander.
    static let threshold: Double = 6
    private(set) var isReading = false

    /// True when this movement starts the reading.
    mutating func moved(x: Double, y: Double) -> Bool {
        guard !isReading, abs(x) >= Self.threshold, abs(x) > abs(y) else { return false }
        isReading = true
        return true
    }

    /// For every way a drag can finish: let go, cancelled, or its graph gone. True when it was
    /// reading, so its owner hears about the end exactly once.
    mutating func end() -> Bool {
        defer { isReading = false }
        return isReading
    }
}
