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
