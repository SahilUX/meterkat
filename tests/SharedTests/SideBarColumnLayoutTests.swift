import CoreGraphics
import XCTest

/// The iPhone Duo side bar's column rules (Shared/SideBarColumnLayout.swift).
final class SideBarColumnLayoutTests: XCTestCase {
    func testItemSizeIsHeldToItsRange() {
        XCTAssertEqual(SideBarColumnLayout.itemSize(scaled: 30), 44)
        XCTAssertEqual(SideBarColumnLayout.itemSize(scaled: 50), 50)
        XCTAssertEqual(SideBarColumnLayout.itemSize(scaled: 200), 64)
    }

    func testMinimumHeightFitsTheLargestItem() {
        // A menu-only column is one item high, at any text size.
        for scaled in stride(from: CGFloat(20), through: 120, by: 4) {
            XCTAssertGreaterThanOrEqual(SideBarColumnLayout.minimumHeight,
                                        SideBarColumnLayout.itemSize(scaled: scaled))
        }
        XCTAssertEqual(SideBarColumnLayout.minimumHeight, 64)
    }

    func testZeroOrMissingTabCountUsesTheFallback() {
        XCTAssertEqual(SideBarColumnLayout.tabCount(reported: nil), SideBarColumnLayout.fallbackTabCount)
        XCTAssertEqual(SideBarColumnLayout.tabCount(reported: 0), SideBarColumnLayout.fallbackTabCount)
        XCTAssertEqual(SideBarColumnLayout.tabCount(reported: -1), SideBarColumnLayout.fallbackTabCount)
        XCTAssertEqual(SideBarColumnLayout.tabCount(reported: 3), 3)
    }

    // MARK: - Tab search memo

    private final class Token {}

    private func key(_ token: Token, _ region: CGRect) -> TabSearchMemo.Key {
        TabSearchMemo.Key(window: ObjectIdentifier(token), region: region)
    }

    func testAMissIsNotSearchedAgainForTheSameWindowAndRegion() {
        let window = Token()
        let region = CGRect(x: 0, y: 100, width: 84, height: 500)
        var memo = TabSearchMemo()
        XCTAssertTrue(memo.shouldSearch(key(window, region)), "Nothing remembered yet")
        memo.record(found: false, for: key(window, region))
        XCTAssertFalse(memo.shouldSearch(key(window, region)))
    }

    func testAnotherRegionOrWindowSearchesAgain() {
        let window = Token()
        let region = CGRect(x: 0, y: 100, width: 84, height: 500)
        var memo = TabSearchMemo()
        memo.record(found: false, for: key(window, region))
        XCTAssertTrue(memo.shouldSearch(key(window, region.offsetBy(dx: 0, dy: 24))))
        XCTAssertTrue(memo.shouldSearch(key(Token(), region)))
    }

    func testRetryAndAHitSearchAgain() {
        let window = Token()
        let region = CGRect(x: 0, y: 100, width: 84, height: 500)
        var memo = TabSearchMemo()
        memo.record(found: false, for: key(window, region))
        XCTAssertTrue(memo.shouldSearch(key(window, region), retry: true))
        memo.record(found: true, for: key(window, region))
        XCTAssertTrue(memo.shouldSearch(key(window, region)), "A hit leaves no miss to remember")
    }
}
