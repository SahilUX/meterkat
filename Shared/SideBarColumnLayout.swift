import CoreGraphics
import Foundation

/// The numbers and small rules behind the provider column in the iPhone Duo's side bar, kept apart
/// from the UIKit code that measures the bar so they can be tested.
enum SideBarColumnLayout {
    /// The smallest and largest a provider button is, in points. The button scales with the text
    /// size between the two.
    static let itemSizeRange: ClosedRange<CGFloat> = 44...64

    /// The tabs the app has (Usage, Settings), for when the tab bar can't be read.
    static let fallbackTabCount = 2

    /// A button's size at the given text-scaled size, held to `itemSizeRange`.
    static func itemSize(scaled: CGFloat) -> CGFloat {
        min(max(scaled, itemSizeRange.lowerBound), itemSizeRange.upperBound)
    }

    /// The smallest column height reported, at the text-scaled item size. A column that has only the
    /// More menu is one item high, so the floor is that item's size: a larger one reports a column
    /// the bar can't hold at the default text size, and a smaller one lets the item overflow at
    /// large sizes.
    static func minimumHeight(scaled: CGFloat) -> CGFloat {
        itemSize(scaled: scaled)
    }

    /// The tab count to measure with. A tab bar that reports no items hasn't been filled in yet, so
    /// zero means the same as no tab bar: unknown, and the fallback count stands in.
    static func tabCount(reported: Int?) -> Int {
        guard let reported, reported > 0 else { return fallbackTabCount }
        return reported
    }
}

/// Remembers that the tab bar wasn't found for one window at one region, so that search, which walks
/// the window's views, isn't repeated on every layout. A miss expires after `missLifetime`, so a tab
/// bar that arrives late is found by a later layout, and a different window or region is a new search,
/// as is `retry`. The caller passes the time, so a test can set the clock.
struct TabSearchMemo {
    /// What a miss was recorded for.
    struct Key: Equatable {
        let window: ObjectIdentifier
        let region: CGRect
    }

    /// How long, in seconds, a miss stands before the search is made again.
    static let missLifetime: TimeInterval = 1.5

    private struct Miss {
        let key: Key
        let at: TimeInterval
    }

    private var miss: Miss?

    /// Whether to walk the views looking for the tab bar. `now` is a monotonic time in seconds.
    func shouldSearch(_ key: Key, now: TimeInterval, retry: Bool = false) -> Bool {
        if retry { return true }
        guard let miss, miss.key == key else { return true }
        return now - miss.at >= Self.missLifetime
    }

    /// Notes the outcome of a search made for `key` at `now`.
    mutating func record(found: Bool, for key: Key, now: TimeInterval) {
        miss = found ? nil : Miss(key: key, at: now)
    }

    /// Forgets any miss, such as when the view moves to another window.
    mutating func reset() {
        miss = nil
    }
}
