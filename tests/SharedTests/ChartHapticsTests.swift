import XCTest

final class ChartHapticsTests: XCTestCase {
    func testMonotonicTimeCountsSeconds() {
        let before = MonotonicTime.now
        XCTAssertGreaterThanOrEqual(before, 0)
        Thread.sleep(forTimeInterval: 0.05)
        let gap = MonotonicTime.now - before
        XCTAssertGreaterThanOrEqual(gap, 0.05)
        XCTAssertLessThan(gap, 5)
    }

    func testInitialSelectionIsSilentAndRepeatedStepDoesNotTick() {
        var policy = ChartHaptics()
        XCTAssertNil(policy.update(step: 1, time: 0))
        XCTAssertEqual(policy.update(step: 2, time: 0.1), .selection)
        XCTAssertNil(policy.update(step: 2, time: 1))
        XCTAssertEqual(policy.update(step: 1, time: 2), .selection)
    }

    func testLandmarksIncludingFirstTouch() {
        var policy = ChartHaptics()
        XCTAssertEqual(policy.update(step: 50, notable: true, time: 0), .notable)
        XCTAssertNil(policy.update(step: 50, notable: true, time: 1))
        XCTAssertEqual(policy.update(step: 75, notable: true, time: 2), .notable)
        XCTAssertEqual(policy.update(step: 100, notable: true, time: 3), .notable)
    }

    func testThrottleConsumesSkippedStepsAndAppliesToLandmarks() {
        var policy = ChartHaptics()
        XCTAssertEqual(policy.update(step: 0, notable: true, time: 0), .notable)
        XCTAssertNil(policy.update(step: 1, time: 0.01))
        XCTAssertNil(policy.update(step: 2, notable: true, time: 0.02))
        XCTAssertNil(policy.update(step: 2, notable: true, time: 1))
        XCTAssertEqual(policy.update(step: 3, time: 1), .selection)
    }

    func testLandmarksTickWhenJumpedOverAndInsideTheThrottle() {
        var policy = ChartHaptics()
        XCTAssertNil(policy.update(step: 10, landmarks: [50], time: 0))
        XCTAssertEqual(policy.update(step: 20, landmarks: [50], time: 0.1), .selection)
        XCTAssertEqual(policy.update(step: 80, landmarks: [50], time: 0.11), .notable)
        XCTAssertEqual(policy.update(step: 50, notable: true, landmarks: [50], time: 0.12), .notable)
        // Leaving a landmark is an ordinary step.
        XCTAssertNil(policy.update(step: 51, landmarks: [50], time: 0.13))
        XCTAssertEqual(policy.update(step: 52, landmarks: [50], time: 0.2), .selection)
        // Coming back after the pointer was elsewhere doesn't count as crossing.
        XCTAssertNil(policy.update(step: nil, landmarks: [50], time: 0.3))
        XCTAssertNil(policy.update(step: 10, landmarks: [50], time: 0.4))
    }

    func testEndRestartsInspectionWithoutResettingThrottle() {
        var policy = ChartHaptics()
        XCTAssertEqual(policy.update(step: 0, notable: true, time: 0), .notable)
        XCTAssertNil(policy.update(step: nil, time: 0.01))
        XCTAssertNil(policy.update(step: 0, notable: true, time: 0.02))
        XCTAssertNil(policy.update(step: nil, time: 1))
        XCTAssertNil(policy.update(step: 1, time: 1))
        XCTAssertEqual(policy.update(step: 2, time: 1.1), .selection)
    }

    func testStepUsesSamplesLandmarksAndUniformGrid() {
        let range = 0.0...1000.0
        XCTAssertEqual(ChartHaptics.step(at: 122, range: range, samples: [123], notable: []), 123)
        XCTAssertEqual(ChartHaptics.step(at: 456, range: range, samples: [], notable: [455]), 455)
        XCTAssertEqual(ChartHaptics.step(at: 331, range: range, samples: [], notable: []), 330)
        XCTAssertEqual(ChartHaptics.step(at: 1100, range: range, samples: [], notable: [1000]), 1000)
        XCTAssertNil(ChartHaptics.step(at: .nan, range: range, samples: [], notable: []))
    }

    func testFastSwipeNeverExceedsThirtyTicksPerSecond() {
        var policy = ChartHaptics()
        var ticks = 0
        for index in 0..<1000 {
            if policy.update(step: Double(index), notable: true, time: Double(index) / 1000) != nil { ticks += 1 }
        }
        XCTAssertLessThanOrEqual(ticks, 30)
    }

    func testInspectionStopsAtNowWithoutForecast() {
        XCTAssertEqual(ChartInspection.limit(nowX: 40, length: 100, hasForecast: false), 40)
        XCTAssertEqual(ChartInspection.limit(nowX: 40, length: 100, hasForecast: true), 100)
        XCTAssertEqual(ChartInspection.limit(nowX: 140, length: 100, hasForecast: false), 100)
    }
}

final class HoverHapticsTests: XCTestCase {
    /// A graph 100 points wide with Now at 50 and one step to a point, and the pointer moving over it.
    private struct Graph {
        var haptics = ChartHaptics()
        var hover = GraphHover()
        var frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        var now = 50.0

        mutating func point(_ x: Double, y: Double = 10, at time: TimeInterval) -> ChartHaptics.Tick? {
            let from = hover.moved(to: CGPoint(x: x, y: y), graph: frame, time: time)
            return haptics.hover(from: from.flatMap { step($0.x) }, to: step(x), notable: step(x) == now,
                                 landmarks: [now], time: time)
        }

        mutating func leave() {
            hover.end()
            _ = haptics.hover(from: nil, to: nil, time: 0)
        }

        mutating func drag(_ x: Double, at time: TimeInterval) -> ChartHaptics.Tick? {
            hover.end()
            return haptics.update(step: step(x), notable: step(x) == now, landmarks: [now], time: time)
        }

        func step(_ x: Double) -> Double? {
            ChartHaptics.step(at: x, range: 0...100, samples: [], notable: [now])
        }
    }

    func testEnteringIsSilentEvenAtNow() {
        var graph = Graph()
        XCTAssertNil(graph.point(50, at: 0))
        graph.leave()
        XCTAssertNil(graph.point(20, at: 1))
        graph.leave()
        // Out on one side and in again on the other: Now wasn't crossed.
        XCTAssertNil(graph.point(80, at: 2))
        XCTAssertEqual(graph.point(81, at: 3), .selection)
    }

    func testOneTickPerStep() {
        var graph = Graph()
        XCTAssertNil(graph.point(10, at: 0))
        XCTAssertNil(graph.point(10.2, at: 1))
        XCTAssertEqual(graph.point(11, at: 2), .selection)
        XCTAssertNil(graph.point(11.3, at: 3))
        XCTAssertNil(graph.point(11.3, y: 40, at: 4))
        XCTAssertEqual(graph.point(12, at: 5), .selection)
        XCTAssertEqual(graph.point(11, at: 6), .selection)
    }

    func testNowIsStrongerAndTicksOnceAtAnySpeed() {
        for gap in [1.0, 0.01] {
            var graph = Graph()
            var ticks: [ChartHaptics.Tick?] = []
            for (index, x) in stride(from: 47.0, through: 53, by: 0.5).enumerated() {
                ticks.append(graph.point(x, at: Double(index) * gap))
            }
            XCTAssertEqual(ticks.filter { $0 == .notable }.count, 1, "\(gap)")
        }
        var graph = Graph()
        XCTAssertNil(graph.point(10, at: 0))
        XCTAssertEqual(graph.point(90, at: 0.01), .notable)
    }

    func testFastSweepIsLimited() {
        var graph = Graph()
        var ticks = 0
        for index in 0..<1000 where graph.point(Double(index % 45), at: Double(index) / 1000) != nil { ticks += 1 }
        XCTAssertGreaterThan(ticks, 10)
        XCTAssertLessThanOrEqual(ticks, 30)
    }

    func testScrollingUnderTheStillPointerIsSilent() {
        var graph = Graph()
        XCTAssertNil(graph.point(48, y: 10, at: 0))
        for index in 1...20 {
            // Sideways too, so that the reading changes and passes Now.
            graph.frame.origin = CGPoint(x: -index, y: -index)
            XCTAssertNil(graph.point(48 + Double(index), y: 10 + Double(index), at: Double(index) / 60))
        }
        // The pointer moving while the page still glides counts as part of the scroll.
        XCTAssertNil(graph.point(69, y: 30, at: 20.5 / 60))
        XCTAssertEqual(graph.point(70, y: 30, at: 2), .selection)
    }

    func testRefreshUnderTheStillPointerIsSilent() {
        var graph = Graph()
        XCTAssertNil(graph.point(40, at: 0))
        XCTAssertNil(graph.point(40.2, at: 1))
        graph.now = 30
        XCTAssertNil(graph.point(40.2, at: 2))
        // Now went past the pointer, not the pointer past Now.
        XCTAssertEqual(graph.point(41, at: 3), .selection)
        graph.now = 41
        XCTAssertNil(graph.point(41, at: 4))
        XCTAssertEqual(graph.point(42, at: 5), .selection)
    }

    func testLeavingBySideButNotThroughTopOrBottom() {
        let plot = CGRect(x: 0, y: 0, width: 100, height: 100)
        func left(_ x: Double, _ y: Double, _ toX: Double, _ toY: Double) -> Bool {
            GraphHover.leftBySide(from: CGPoint(x: x, y: y), to: CGPoint(x: toX, y: toY), plot: plot)
        }
        XCTAssertTrue(left(90, 50, 130, 50))
        XCTAssertTrue(left(10, 50, -30, 50))
        XCTAssertTrue(left(90, 90, 130, 120))
        XCTAssertTrue(left(100, 50, 101, 50))
        XCTAssertFalse(left(90, 90, 91, 120))
        XCTAssertFalse(left(50, 90, 130, 120))
        XCTAssertFalse(left(50, 10, 50, -10))
        XCTAssertFalse(left(90, 50, 95, 50))
        XCTAssertFalse(left(110, 50, 130, 50))
    }

    func testLeavingPastNowAtTheEdgeTicksOnce() {
        var graph = Graph()
        graph.now = 100
        XCTAssertNil(graph.point(90, at: 0))
        // Read at the edge, as the view does for a pointer that is now outside.
        XCTAssertEqual(graph.haptics.hover(from: graph.step(90), to: graph.step(140), notable: true,
                                           landmarks: [100], time: 0.01), .notable)
        // It had already reached Now inside.
        XCTAssertNil(graph.haptics.hover(from: graph.step(99.8), to: graph.step(140), notable: true,
                                         landmarks: [100], time: 1))
    }

    func testDragAfterHoverTicksAsWithoutIt() {
        let path: [(Double, TimeInterval)] = [(20, 2), (21, 2.1), (22, 2.11), (49, 2.2), (50, 2.21), (90, 2.3)]
        var dragged = Graph()
        var both = Graph()
        XCTAssertNil(both.point(15, at: 0))
        XCTAssertEqual(both.point(18, at: 1), .selection)
        XCTAssertEqual(path.map { both.drag($0.0, at: $0.1) }, path.map { dragged.drag($0.0, at: $0.1) })
    }

    func testDragDoesNotRepeatTheTickHoverGave() {
        var graph = Graph()
        XCTAssertNil(graph.point(49, at: 0))
        XCTAssertEqual(graph.point(50, at: 1), .notable)
        XCTAssertNil(graph.point(50.2, at: 2))
        XCTAssertNil(graph.drag(50, at: 3))
        XCTAssertEqual(graph.drag(51, at: 4), .selection)
        XCTAssertEqual(graph.drag(50, at: 5), .notable)

        // Without that tick, a drag that starts at Now gives its own.
        var entered = Graph()
        XCTAssertNil(entered.point(50, at: 0))
        XCTAssertEqual(entered.drag(50, at: 1), .notable)
    }
}

final class GraphDragTests: XCTestCase {
    func testClickWithJitterNeverReads() {
        var press = GraphDrag()
        XCTAssertFalse(press.moved(x: 3, y: 2))
        XCTAssertFalse(press.moved(x: -5, y: 0))
        XCTAssertFalse(press.isReading)
        XCTAssertFalse(press.end())
    }

    func testSlightlyVerticalStartStillReadsOnceSideways() {
        var press = GraphDrag()
        XCTAssertFalse(press.moved(x: 2, y: 8))
        XCTAssertFalse(press.moved(x: 8, y: 9))
        XCTAssertTrue(press.moved(x: 20, y: 9))
        XCTAssertTrue(press.isReading)
        // Only the first sideways movement starts it, and wandering off doesn't stop it.
        XCTAssertFalse(press.moved(x: 30, y: 9))
        XCTAssertFalse(press.moved(x: 5, y: 60))
        XCTAssertTrue(press.isReading)
    }

    func testVerticalDragDoesNotRead() {
        var press = GraphDrag()
        for y in stride(from: 1.0, through: 100, by: 3) { XCTAssertFalse(press.moved(x: 4, y: y)) }
        XCTAssertFalse(press.end())
    }

    func testEndReportsAReadingOnceAndTheNextPressStartsOver() {
        var press = GraphDrag()
        XCTAssertTrue(press.moved(x: -10, y: 0))
        XCTAssertTrue(press.end())
        XCTAssertFalse(press.end())
        XCTAssertFalse(press.isReading)
        XCTAssertTrue(press.moved(x: 10, y: 0))
    }

    func testBrokenCoordinatesDoNotRead() {
        var press = GraphDrag()
        XCTAssertFalse(press.moved(x: .nan, y: 0))
        XCTAssertFalse(press.moved(x: 10, y: .nan))
        XCTAssertFalse(press.isReading)
    }
}
