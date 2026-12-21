import XCTest

final class BarSlideTests: XCTestCase {
    func testGeometryAndRTL() {
        XCTAssertEqual(BarSlide.item(at: 70, frames: [50...100, 0...49]), 0)
        XCTAssertNil(BarSlide.item(at: .nan, frames: [0...44]))
        XCTAssertNil(BarSlide.item(at: 45, frames: [0...44, 48...92]))
    }
    func testScrollVersusSlide() {
        XCTAssertFalse(BarSlide.activates(overflow: true, held: 0.1, dx: 30, dy: 1))
        XCTAssertTrue(BarSlide.activates(overflow: true, held: 0.4, dx: 30, dy: 1))
        XCTAssertTrue(BarSlide.activates(overflow: false, held: 0, dx: -10, dy: 1))
        XCTAssertFalse(BarSlide.activates(overflow: false, held: 1, dx: 5, dy: 20))
    }
    func testEdgeAndCancellation() {
        XCTAssertEqual(BarSlide.edge(at: 1, width: 200, active: true), -1)
        XCTAssertEqual(BarSlide.edge(at: 199, width: 200, active: true), 1)
        XCTAssertEqual(BarSlide.edge(at: 1, width: 200, active: false), 0)
        XCTAssertTrue(BarSlide.cancelled(y: -25, height: 44))
        XCTAssertFalse(BarSlide.cancelled(y: 44, height: 44))
    }
}
