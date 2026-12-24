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
