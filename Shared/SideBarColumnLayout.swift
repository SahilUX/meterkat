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

    /// The smallest column height reported. A column that has only the More menu is one button
    /// high, and a button grows to the largest item size at large text sizes, so the floor is that
    /// size. A lower one reports a column the bar can't hold and the item overflows.
    static var minimumHeight: CGFloat { itemSizeRange.upperBound }

    /// The tab count to measure with. A tab bar that reports no items hasn't been filled in yet, so
    /// zero means the same as no tab bar: unknown, and the fallback count stands in.
    static func tabCount(reported: Int?) -> Int {
        guard let reported, reported > 0 else { return fallbackTabCount }
        return reported
    }
}

/// Remembers that the tabs weren't found for one window at one region, so that search, which walks
/// the window's views, isn't repeated on every layout. A different window or region is a new search,
/// and so is `retry`, for a look after the tabs have had time to settle.
struct TabSearchMemo {
    /// What a miss was recorded for.
    struct Key: Equatable {
        let window: ObjectIdentifier
        let region: CGRect
    }

    private var missed: Key?

    /// Whether to walk the views looking for the tabs.
    func shouldSearch(_ key: Key, retry: Bool = false) -> Bool {
        retry || missed != key
    }

    /// Notes the outcome of a search made for `key`.
    mutating func record(found: Bool, for key: Key) {
        missed = found ? nil : key
    }
}
