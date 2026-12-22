import XCTest

final class BarSlideTests: XCTestCase {
    func testGeometryAndRTL() {
        XCTAssertEqual(BarSlide.item(at: 70, width: 100, frames: [50...100, 0...49]), 0)
        XCTAssertNil(BarSlide.item(at: .nan, width: 100, frames: [0...44]))
        XCTAssertNil(BarSlide.item(at: 10, width: 100, frames: []))
    }
    func testGapsPickTheNearestItem() {
        XCTAssertEqual(BarSlide.item(at: 45, width: 92, frames: [0...44, 48...92]), 0)
        XCTAssertEqual(BarSlide.item(at: 47, width: 92, frames: [0...44, 48...92]), 1)
    }
    func testPastTheEndNeverPicksAHiddenItem() {
        let scrolled: [ClosedRange<Double>] = [-52...(-8), -4...40, 44...88, 92...136]
        XCTAssertEqual(BarSlide.item(at: -12, width: 90, frames: scrolled), 1)
        XCTAssertEqual(BarSlide.item(at: 102, width: 90, frames: scrolled), 2)
        XCTAssertEqual(BarSlide.item(at: 95, width: 90, frames: [43...87, 91...135]), 0)
    }
    func testScrollVersusSlide() {
        XCTAssertTrue(BarSlide.activates(dx: -10, dy: 1))
        XCTAssertFalse(BarSlide.activates(dx: 7, dy: 1))
        XCTAssertFalse(BarSlide.activates(dx: 10, dy: 20))
    }
    func testPhysicalEdgesInBothDirections() {
        XCTAssertEqual(BarSlide.nextItem(current: 5, count: 12, physicalEdge: -1, rightToLeft: false), 4)
        XCTAssertEqual(BarSlide.nextItem(current: 5, count: 12, physicalEdge: 1, rightToLeft: false), 6)
        XCTAssertEqual(BarSlide.nextItem(current: 5, count: 12, physicalEdge: -1, rightToLeft: true), 6)
        XCTAssertEqual(BarSlide.nextItem(current: 5, count: 12, physicalEdge: 1, rightToLeft: true), 4)
        XCTAssertEqual(BarSlide.nextItem(current: 0, count: 12, physicalEdge: -1, rightToLeft: false), 0)
        XCTAssertEqual(BarSlide.nextItem(current: 11, count: 12, physicalEdge: -1, rightToLeft: true), 11)
    }
    func testEdgeAndCancellation() {
        XCTAssertEqual(BarSlide.edge(at: 1, width: 200), -1)
        XCTAssertEqual(BarSlide.edge(at: 199, width: 200), 1)
        XCTAssertEqual(BarSlide.edge(at: -10, width: 200), -1)
        XCTAssertEqual(BarSlide.edge(at: 210, width: 200), 1)
        XCTAssertEqual(BarSlide.edge(at: 100, width: 200), 0)
        XCTAssertTrue(BarSlide.cancelled(y: -25, height: 44))
        XCTAssertFalse(BarSlide.cancelled(y: 44, height: 44))
    }
}
