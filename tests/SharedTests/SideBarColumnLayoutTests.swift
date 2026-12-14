import CoreGraphics
import XCTest

/// The iPhone Duo side bar's column rules (Shared/SideBarColumnLayout.swift).
final class SideBarColumnLayoutTests: XCTestCase {
    func testItemSizeIsHeldToItsRange() {
        XCTAssertEqual(SideBarColumnLayout.itemSize(scaled: 30), 44)
        XCTAssertEqual(SideBarColumnLayout.itemSize(scaled: 50), 50)
        XCTAssertEqual(SideBarColumnLayout.itemSize(scaled: 200), 64)
    }

    func testMinimumHeightFollowsTheItemSize() {
        // A menu-only column is one item high at the current text size: 44 at the default size, not
        // the largest item size, and growing with the text up to 64.
        XCTAssertEqual(SideBarColumnLayout.minimumHeight(scaled: 44), 44)
        XCTAssertEqual(SideBarColumnLayout.minimumHeight(scaled: 52), 52)
        XCTAssertEqual(SideBarColumnLayout.minimumHeight(scaled: 120), 64)
        for scaled in stride(from: CGFloat(20), through: 120, by: 4) {
            XCTAssertEqual(SideBarColumnLayout.minimumHeight(scaled: scaled),
                           SideBarColumnLayout.itemSize(scaled: scaled))
        }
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

    private let region = CGRect(x: 0, y: 100, width: 84, height: 500)

    func testAMissIsNotSearchedAgainForTheSameWindowAndRegion() {
        let window = Token()
        var memo = TabSearchMemo()
        XCTAssertTrue(memo.shouldSearch(key(window, region), now: 10), "Nothing remembered yet")
        memo.record(found: false, for: key(window, region), now: 10)
        XCTAssertFalse(memo.shouldSearch(key(window, region), now: 10))
        XCTAssertFalse(memo.shouldSearch(key(window, region), now: 11))
    }

    func testAMissExpires() {
        let window = Token()
        var memo = TabSearchMemo()
        memo.record(found: false, for: key(window, region), now: 10)
        let lifetime = TabSearchMemo.missLifetime
        XCTAssertFalse(memo.shouldSearch(key(window, region), now: 10 + lifetime - 0.01))
        XCTAssertTrue(memo.shouldSearch(key(window, region), now: 10 + lifetime),
                      "A tab bar that turns up later is looked for again at the same region")
        // Missing again starts a new wait from that time.
        memo.record(found: false, for: key(window, region), now: 10 + lifetime)
        XCTAssertFalse(memo.shouldSearch(key(window, region), now: 10 + lifetime + 1))
        XCTAssertTrue(memo.shouldSearch(key(window, region), now: 10 + 2 * lifetime))
    }

    func testAnotherRegionOrWindowSearchesAgain() {
        let window = Token()
        var memo = TabSearchMemo()
        memo.record(found: false, for: key(window, region), now: 10)
        XCTAssertTrue(memo.shouldSearch(key(window, region.offsetBy(dx: 0, dy: 24)), now: 10))
        XCTAssertTrue(memo.shouldSearch(key(Token(), region), now: 10))
    }

    func testRetryResetAndAHitSearchAgain() {
        let window = Token()
        var memo = TabSearchMemo()
        memo.record(found: false, for: key(window, region), now: 10)
        XCTAssertTrue(memo.shouldSearch(key(window, region), now: 10, retry: true))
        memo.reset()
        XCTAssertTrue(memo.shouldSearch(key(window, region), now: 10), "A new window starts clean")
        memo.record(found: false, for: key(window, region), now: 10)
        memo.record(found: true, for: key(window, region), now: 10)
        XCTAssertTrue(memo.shouldSearch(key(window, region), now: 10), "A hit leaves no miss to remember")
    }
}
