import XCTest

final class SectionRailTests: XCTestCase {
    /// Content 2000 tall in a window 600 tall, so the page scrolls to 1400.
    private func model(offset: CGFloat = 0) -> SectionRailModel {
        let model = SectionRailModel(minimumSections: 2)
        model.update(sections: [("D", 1900), ("B", 500), ("A", 100), ("C", 1700)]
            .map { RailSection(id: $0.0, title: $0.0, y: $0.1) })
        model.update(offset: offset, contentHeight: 2000, viewportHeight: 600)
        return model
    }

    func testHiddenWhenThePageFitsOrHasOneSection() {
        let model = model()
        XCTAssertTrue(model.isShown)
        model.update(offset: 0, contentHeight: 600, viewportHeight: 600)
        XCTAssertFalse(model.isShown)
        model.update(offset: 0, contentHeight: 2000, viewportHeight: 600)
        model.update(sections: [RailSection(id: "A", title: "A", y: 0)])
        XCTAssertFalse(model.isShown)
    }

    func testFollowsSectionsComingAndGoing() {
        let model = SectionRailModel(minimumSections: 3)
        let all = [("A", 100), ("B", 500), ("C", 900)].map { RailSection(id: $0.0, title: $0.0, y: $0.1) }
        model.update(offset: 1000, contentHeight: 1600, viewportHeight: 600)
        model.update(sections: Array(all.prefix(2)))
        XCTAssertFalse(model.isShown)
        model.update(sections: all)
        XCTAssertTrue(model.isShown)
        XCTAssertEqual(model.current, 2)
        model.update(sections: Array(all.prefix(2)))
        XCTAssertFalse(model.isShown)
        XCTAssertEqual(model.current, 1)
    }

    func testNeverShowsOneSection() {
        let model = SectionRailModel(minimumSections: 0)
        model.update(offset: 0, contentHeight: 2000, viewportHeight: 600)
        model.update(sections: [RailSection(id: "A", title: "A", y: 0)])
        XCTAssertFalse(model.isShown)
    }

    func testSectionsAreInPageOrderAndTheCurrentOneFollowsTheScroll() {
        XCTAssertEqual(model().sections.map(\.id), ["A", "B", "C", "D"])
        XCTAssertEqual(model().current, 0)
        XCTAssertEqual(model(offset: 480).current, 0)
        XCTAssertEqual(model(offset: 492).current, 1)
        XCTAssertEqual(model(offset: 1400).current, 3)
    }

    func testEverySectionIsCurrentSomewhereAsThePageScrolls() {
        let model = model()
        var seen: [String] = []
        for offset in stride(from: CGFloat(0), through: 1400, by: 1) {
            model.update(offset: offset, contentHeight: 2000, viewportHeight: 600)
            let id = model.sections[model.current].id
            if seen.last != id { seen.append(id) }
            // C starts at 1700, so before 1100 it is still below the window.
            if offset < 1100 { XCTAssertNotEqual(id, "C") }
        }
        XCTAssertEqual(seen, ["A", "B", "C", "D"])
    }

    func testAJumpStaysCurrentWhereThePageEndsFirst() {
        let model = model()
        XCTAssertEqual(model.jump(to: 2), 1400)
        XCTAssertEqual(model.current, 2)
        model.update(offset: 700, contentHeight: 2000, viewportHeight: 600)
        XCTAssertEqual(model.current, 2, "Still on its way")
        model.update(offset: 1400, contentHeight: 2000, viewportHeight: 600)
        XCTAssertEqual(model.current, 2)
        model.update(offset: 600, contentHeight: 2000, viewportHeight: 600)
        XCTAssertEqual(model.current, 1, "Scrolled away")
    }

    func testScrollingByHandEndsAJump() {
        let model = model()
        _ = model.jump(to: 3)
        model.update(offset: 500, contentHeight: 2000, viewportHeight: 600)
        model.scrolledByHand()
        XCTAssertEqual(model.current, 1)
    }

    func testFirstSectionGoesToTheTopAndAMissingOneNowhere() {
        XCTAssertEqual(model(offset: 900).jump(to: 0), 0)
        XCTAssertNil(model().jump(to: 4))
    }

    func testNearestTick() {
        XCTAssertEqual([-50, 4, 6, 24, 300].map { SectionRailModel.index(at: $0, spacing: 10, count: 4) }, [0, 0, 1, 2, 3])
        XCTAssertEqual(SectionRailModel.index(at: 20, spacing: 0, count: 4), 0)
    }
}
