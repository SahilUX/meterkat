import SwiftUI

// Helpers for the iPhone Duo's fold. The fold is a reserved region that is only active
// while the phone is half-open, so on every other phone and in every other pose
// these modifiers change nothing. They act only on a vertical fold, the one a book-style
// half-open phone has. A horizontal fold (tabletop, or a rotated half-open phone) leaves
// the layout as it is.

/// Widths shared by the onboarding steps and the other screens that keep a phone-sized
/// column on the iPhone Duo.
enum DuoColumn {
    /// The widest a step or empty state grows, padding included.
    static let width: CGFloat = 520
    /// The side padding of a step's column.
    static let padding: CGFloat = 24
}

extension View {
    /// Moves a small, centred control sideways, by the shorter way, so it isn't across
    /// the fold. The control stays where it is when it doesn't fit on either side of the
    /// fold, so it never leaves the window.
    func avoidingFold(gap: CGFloat = 8) -> some View {
        modifier(FoldAvoidance(gap: gap))
    }

    /// Narrows a wide control to the larger side of the fold and puts it against that
    /// side's outer edge, so it isn't across the fold.
    ///
    /// On both Duo displays, with the phone closed, open or half-open, the control is
    /// also held to `maxWidth` (the width of the column above it) and centred. That
    /// holds only where the system's vertical-bar signal is set, so other iPhones keep
    /// their full-width control.
    @ViewBuilder
    func fittingBesideFold(maxWidth: CGFloat, gap: CGFloat = 8) -> some View {
        if #available(iOS 27.1, *) {
            modifier(FoldFit(maxWidth: maxWidth, gap: gap))
        } else {
            self
        }
    }
}

/// Where the active vertical fold lies across a row, in the row's own coordinates.
private struct FoldSpan: Equatable {
    var minX: CGFloat
    var maxX: CGFloat

    /// Nil when there is no active fold, when it isn't a vertical strip across the
    /// whole row, or when it isn't over the row.
    @available(iOS 27.1, *)
    static func vertical(in proxy: GeometryProxy) -> FoldSpan? {
        guard let fold = proxy.reservedRegions(kind: .division).first else { return nil }
        let frame = fold.frame
        // A vertical fold is a tall, thin strip narrower than the row; a horizontal one is
        // wide and short. Don't compare its height with the row's: a scrolling column can be
        // taller than the screen, and the fold must still be avoided there.
        guard frame.height > frame.width * 2, frame.width < proxy.size.width else { return nil }
        guard frame.maxX > 0, frame.minX < proxy.size.width else { return nil }
        return FoldSpan(minX: frame.minX, maxX: frame.maxX)
    }
}

private struct FoldAvoidance: ViewModifier {
    let gap: CGFloat
    /// The row the control is centred in, and the fold across it.
    @State private var row = Row(width: 0, fold: nil)
    @State private var contentWidth: CGFloat = 0

    struct Row: Equatable {
        var width: CGFloat
        var fold: FoldSpan?
    }

    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            // The control is measured before it moves, and the row after, so the move doesn't change what is measured.
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { contentWidth = $0 }
                .offset(x: shift)
                .animation(.default, value: shift)
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: Row.self) { proxy in
                    Row(width: proxy.size.width, fold: FoldSpan.vertical(in: proxy))
                } action: { row = $0 }
        } else {
            content
        }
    }

    /// How far to move the control to clear the fold, by the shorter way. Zero when the
    /// control isn't over the fold, or fits on neither side of it.
    private var shift: CGFloat {
        guard let fold = row.fold, contentWidth > 0, contentWidth < row.width else { return 0 }
        let left = (row.width - contentWidth) / 2
        let right = left + contentWidth
        guard right > fold.minX, left < fold.maxX else { return 0 }
        var options: [CGFloat] = []
        let toTheLeft = fold.minX - gap - right
        if left + toTheLeft >= 0 { options.append(toTheLeft) }
        let toTheRight = fold.maxX + gap - left
        if right + toTheRight <= row.width { options.append(toTheRight) }
        return options.min { abs($0) < abs($1) } ?? 0
    }
}

@available(iOS 27.1, *)
private struct FoldFit: ViewModifier {
    let maxWidth: CGFloat
    let gap: CGFloat
    @Environment(\.toolbarVerticalEdge) private var verticalEdge
    @State private var side: Side?

    /// The part of the row left for the control beside the fold.
    struct Side: Equatable {
        var width: CGFloat
        var alignment: Alignment
    }

    /// Narrower than this isn't worth squeezing a control into.
    private static let narrowest: CGFloat = 200

    func body(content: Content) -> some View {
        let cap: CGFloat = verticalEdge == nil ? .infinity : maxWidth
        let width = min(cap, side?.width ?? .infinity)
        // The outer box is measured, so what the inner frame does can't change the result.
        let fitted = content
            .frame(maxWidth: width, alignment: side?.alignment ?? .center)
            .frame(maxWidth: .infinity, alignment: side?.alignment ?? .center)
            .animation(.default, value: side)
        return fitted.onGeometryChange(for: Side?.self) { proxy in
            Self.side(for: proxy, gap: gap)
        } action: { side = $0 }
    }

    private static func side(for proxy: GeometryProxy, gap: CGFloat) -> Side? {
        guard let fold = FoldSpan.vertical(in: proxy) else { return nil }
        let leading = max(fold.minX - gap, 0)
        let trailing = max(proxy.size.width - fold.maxX - gap, 0)
        let larger = leading >= trailing
            ? Side(width: leading, alignment: .leading)
            : Side(width: trailing, alignment: .trailing)
        return larger.width >= narrowest ? larger : nil
    }
}

// MARK: - Two columns beside the fold

extension View {
    /// The space above this block when `FoldColumns` puts it under another block in the
    /// same column. Nil keeps the container's spacing.
    @ViewBuilder
    func foldColumnSpacing(_ spacing: CGFloat?) -> some View {
        if #available(iOS 18.0, *) {
            containerValue(\.foldColumnSpacing, spacing)
        } else {
            self
        }
    }

    /// Lets this block start the second column of `FoldColumns`. Leave it off a block
    /// that reads with the one above it, such as the first graph under its legend.
    @ViewBuilder
    func foldColumnBreak(_ allowed: Bool = true) -> some View {
        if #available(iOS 18.0, *) {
            containerValue(\.foldColumnBreak, allowed)
        } else {
            self
        }
    }
}

extension EnvironmentValues {
    @Entry fileprivate var foldColumnsScroll: FoldColumnsScroll?
}

@available(iOS 18.0, *)
extension ContainerValues {
    @Entry var foldColumnSpacing: CGFloat? = nil
    @Entry var foldColumnBreak = false
}

private struct FoldColumnSpacingKey: LayoutValueKey {
    static let defaultValue: CGFloat? = nil
}

private struct FoldColumnBreakKey: LayoutValueKey {
    static let defaultValue = false
}

/// A block's view id, so the layout's choice of break follows the block, not its index.
private struct FoldColumnBlockKey: LayoutValueKey {
    static let defaultValue: AnyHashable? = nil
}

/// Where the iPhone Duo's fold and a `FoldColumns` page lie across the scroll view that
/// holds the page. Keep it in state above the scroll view, so a new page draws its two
/// columns on its first frame.
struct FoldColumnsGeometry: Equatable {
    /// The active vertical fold, in the scroll view's coordinates.
    fileprivate var fold: FoldSpan?
    /// The page's left edge and width, in the scroll view's coordinates.
    fileprivate var pageMinX: CGFloat?
    fileprivate var pageWidth: CGFloat = 0

    fileprivate static let space = "FoldColumns.scrollView"

    init() {}

    fileprivate func split(gutter: CGFloat) -> FoldColumnSplit? {
        guard let fold, let pageMinX else { return nil }
        return FoldColumnSplit(foldMinX: fold.minX - pageMinX, foldMaxX: fold.maxX - pageMinX,
                               width: pageWidth, gutter: gutter)
    }
}

extension View {
    /// Measures the fold across this scroll view for the `FoldColumns` page inside it,
    /// and lets the page scroll it back to the reader's place after a fold. The scroll
    /// view is measured, not the page, because the page moves off screen while it
    /// scrolls and changes height when it splits, and the fold must still be found.
    ///
    /// Use it in place of `.id(page)` on the scroll view: each page gets a new scroll
    /// view that starts at the top, with nothing carried over from the page before.
    /// The fold's measurement is kept across pages.
    @ViewBuilder
    func measuringFoldColumns<Page: Hashable>(_ geometry: Binding<FoldColumnsGeometry>, page: Page) -> some View {
        if #available(iOS 27.1, *) {
            // Applied on every iPhone and in every pose, so a flicker of the vertical-bar
            // signal can't rebuild the scroll view. None of it changes what is drawn.
            modifier(FoldColumnsScrolling())
                .id(page)
                .coordinateSpace(.named(FoldColumnsGeometry.space))
                .onGeometryChange(for: FoldSpan?.self) { FoldSpan.vertical(in: $0) } action: {
                    geometry.wrappedValue.fold = $0
                }
        } else {
            id(page)
        }
    }
}

/// The scroll view's position, kept per page: it sits inside the page's `.id`.
@available(iOS 27.1, *)
private struct FoldColumnsScrolling: ViewModifier {
    @State private var position = ScrollPosition()
    @State private var tracker = ScrollTracker()

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .environment(\.foldColumnsScroll, FoldColumnsScroll(tracker: tracker) { y in
                position.scrollTo(y: y)
            })
            .onScrollGeometryChange(for: ScrollExtent.self) { geometry in
                let top = -geometry.contentInsets.top
                let height = geometry.visibleRect.height
                let end = geometry.contentSize.height + geometry.contentInsets.bottom - height
                return ScrollExtent(offset: geometry.contentOffset.y, top: top, end: max(end, top),
                                    height: height)
            } action: { _, extent in
                tracker.moved(to: extent)
            }
            .onScrollPhaseChange { _, phase in
                tracker.phaseChanged(isIdle: phase == .idle)
            }
            // What the tracker is waiting to run holds the tracker, through the page's
            // views. A page that goes away mid-scroll never settles, so let go here.
            .onDisappear { tracker.cancel() }
    }
}

/// How far a scroll view is scrolled, and how far it can be.
private struct ScrollExtent: Equatable {
    var offset: CGFloat = 0
    /// The offset at the top of the content, and at its end.
    var top: CGFloat = 0
    var end: CGFloat = 0
    /// The height of the scroll view: one screenful.
    var height: CGFloat = 0

    /// False when the scroll view is already as far as it goes in that direction.
    func canScroll(by distance: CGFloat) -> Bool {
        distance > 0 ? offset < end - 1 : offset > top + 1
    }
}

/// The scroll view's offset and phase, and a restore waiting for the scroll view to
/// settle. A class, so scrolling updates it without redrawing anything.
private final class ScrollTracker {
    private(set) var extent = ScrollExtent()
    private(set) var isIdle = true
    /// Runs once the scroll view stops moving, and the offset it was held at.
    var pending: (run: () -> Void, offset: CGFloat)?
    /// Told where a scroll started by `FoldColumnsScroll.by(_:)` landed.
    var onLanding: ((CGFloat) -> Void)?

    func moved(to extent: ScrollExtent) {
        let scrolled = extent.offset != self.extent.offset
        self.extent = extent
        if scrolled, let landed = onLanding {
            onLanding = nil
            landed(extent.offset)
        }
    }

    func phaseChanged(isIdle: Bool) {
        self.isIdle = isIdle
        // The reader took over before a programmatic scroll reported where it landed.
        if !isIdle { onLanding = nil }
        if isIdle, let pending {
            self.pending = nil
            // A shorter layout can pull the offset back to its new end. That isn't the
            // reader scrolling, so count from there.
            let start = min(max(pending.offset, extent.top), extent.end)
            // More than a screen away, the reader has moved on: leave them where they are.
            if abs(extent.offset - start) <= extent.height {
                DispatchQueue.main.async(execute: pending.run)
            }
        }
    }

    /// Forgets what is waiting to run.
    func cancel() {
        pending = nil
        onLanding = nil
    }
}

/// Scrolls the scroll view that holds a `FoldColumns` page.
private struct FoldColumnsScroll {
    let tracker: ScrollTracker
    /// Scrolls to an offset. A closure, as `ScrollPosition` is newer than the app's
    /// deployment target.
    let scrollTo: (CGFloat) -> Void

    var offset: CGFloat { tracker.extent.offset }

    /// Runs `action` on the next turn of the main queue, once the scroll view is still:
    /// not dragged, decelerating or showing the refresh control. A later call replaces
    /// one still waiting. One still waiting is dropped if the page has scrolled more than
    /// a screen height by the time it stops, or if the page goes away.
    func whenSettled(_ action: @escaping () -> Void) {
        if tracker.isIdle {
            tracker.pending = nil
            DispatchQueue.main.async(execute: action)
        } else {
            tracker.pending = (action, offset)
        }
    }

    /// Moves the content up by a distance, or down when the distance is negative, and
    /// reports the offset it lands at.
    func by(_ distance: CGFloat, landed: @escaping (CGFloat) -> Void) {
        // At the end already, a scroll past it moves nothing and would report no landing.
        guard abs(distance) >= 1, tracker.extent.canScroll(by: distance) else {
            landed(offset)
            return
        }
        tracker.onLanding = landed
        scrollTo(offset + distance)
    }
}

/// A page that turns into two columns, one on each side of the fold, while the
/// iPhone Duo is half-open like a book. Every other iPhone shows `single` untouched.
///
/// `columns` gives the same content as separate blocks. On the Duo they are laid out
/// by one layout in every pose: a plain column, like `single`, unless the phone is
/// half-open. Folding or unfolding then only moves the blocks, so each view keeps its
/// state and VoiceOver its focus, and the block at the top of the screen is scrolled
/// back to the top.
///
/// In two columns the blocks keep their order: the first column takes blocks from the
/// top, the second takes the rest, and the second column starts at the block marked
/// `foldColumnBreak()` that leaves the taller column shortest. Each column runs from
/// its edge of the container to `gutter` short of the fold, so the container's own
/// margin is the outer one. VoiceOver reads the first column, then the second.
///
/// Put the page in a `ScrollView` that has `measuringFoldColumns(_:page:)` with the same
/// `geometry`.
struct FoldColumns<Single: View, Columns: View>: View {
    @Binding var geometry: FoldColumnsGeometry
    var spacing: CGFloat = 24
    var gutter: CGFloat = 16
    // Closures, so only the layout on screen is built.
    @ViewBuilder var single: () -> Single
    @ViewBuilder var columns: () -> Columns

    var body: some View {
        if #available(iOS 27.1, *) {
            FoldColumnsSwitch(geometry: $geometry, spacing: spacing, gutter: gutter, single: single,
                              columns: columns)
        } else {
            single()
        }
    }
}

@available(iOS 27.1, *)
private struct FoldColumnsSwitch<Single: View, Columns: View>: View {
    @Binding var geometry: FoldColumnsGeometry
    let spacing: CGFloat
    let gutter: CGFloat
    let single: () -> Single
    let columns: () -> Columns
    @Environment(\.toolbarVerticalEdge) private var verticalEdge
    @Environment(\.foldColumnsScroll) private var scroll
    @State private var place = ReadingPlace()

    /// The page's span across the scroll view. Scrolling and the fold don't change it.
    private struct Span: Equatable {
        var minX: CGFloat
        var width: CGFloat
    }

    var body: some View {
        Group {
            // The vertical-bar signal is set on the Duo in every pose and on no other
            // iPhone, so this never switches when the phone folds.
            if verticalEdge != nil {
                blocks(split: geometry.split(gutter: gutter))
            } else {
                single()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Span.self) { proxy in
            let frame = proxy.frame(in: .named(FoldColumnsGeometry.space))
            return Span(minX: frame.minX, width: frame.width)
        } action: { span in
            guard verticalEdge != nil else { return }
            geometry.pageMinX = span.minX
            geometry.pageWidth = span.width
        }
    }

    private func blocks(split: FoldColumnSplit?) -> some View {
        let inColumns = split != nil
        return Group(subviews: columns()) { blocks in
            let layout = split.map { AnyLayout(FoldColumnsLayout(split: $0, spacing: spacing)) }
                ?? AnyLayout(SingleColumnLayout(spacing: spacing))
            layout {
                ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                    let id = AnyHashable(block.id)
                    block
                        // VoiceOver goes by position, which would zigzag between the
                        // columns. Each block is ranked by its order instead.
                        .accessibilityElement(children: .contain)
                        .accessibilitySortPriority(Double(blocks.count - index))
                        .onGeometryChange(for: ReadingPlace.Report.self) { proxy in
                            let frame = proxy.frame(in: .named(FoldColumnsGeometry.space))
                            return ReadingPlace.Report(inColumns: inColumns, order: index, top: frame.minY,
                                                       notScrolledOff: frame.maxY > 0)
                        } action: { report in
                            place.update(report, id: id)
                        }
                        .layoutValue(key: FoldColumnBlockKey.self, value: id)
                        .layoutValue(key: FoldColumnSpacingKey.self, value: block.containerValues.foldColumnSpacing)
                        .layoutValue(key: FoldColumnBreakKey.self, value: block.containerValues.foldColumnBreak)
                }
            }
            // The sort priorities compete only inside the page.
            .accessibilityElement(children: .contain)
            .onChange(of: blocks.map { AnyHashable($0.id) }, initial: true) { _, ids in
                place.keep(only: ids)
            }
        }
        .onChange(of: inColumns) { wasInColumns, _ in
            // Bring the reader's block in the old layout back to the top. Scrolling by
            // its distance from the top works where scrolling to a view's id doesn't find
            // the block inside the layout.
            guard let scroll else { return }
            let anchor = place.anchor(leaving: wasInColumns, offset: scroll.offset)
            // Once the blocks have reported their new places, and the reader's own
            // scrolling or a refresh has stopped, so the page isn't pulled from under them.
            scroll.whenSettled {
                guard let anchor, let top = place.top(of: anchor) else {
                    place.carry(nil)
                    return
                }
                scroll.by(top) { offset in place.carry(anchor, landedAt: offset) }
            }
        }
    }
}

/// Which blocks are on screen in each layout, so the reader's place in one layout is
/// still known after the blocks have moved to the other. Blocks are known by their
/// view's id, so a block appearing or going away doesn't move the place to another.
/// A plain class: scrolling updates it, and nothing on screen depends on it.
private final class ReadingPlace {
    struct Report: Equatable {
        var inColumns: Bool
        /// The block's place in reading order.
        var order: Int
        /// The block's top, from the top of the scroll view.
        var top: CGFloat
        /// The block's bottom is below the top of the scroll view: it is on screen, or
        /// further down the page. Of these, the first in reading order is the topmost
        /// block the reader can see.
        var notScrolledOff: Bool
    }

    /// Each block's latest top, from the top of the scroll view.
    private var tops: [AnyHashable: CGFloat] = [:]
    /// Each block's place in reading order.
    private var order: [AnyHashable: Int] = [:]
    /// The blocks not scrolled off the top in each layout.
    private var notScrolledOff: [Bool: Set<AnyHashable>] = [:]
    /// The block the last change of layout brought to the top, and the scroll offset it
    /// landed at.
    private var carried: (id: AnyHashable, offset: CGFloat)?

    func top(of id: AnyHashable) -> CGFloat? { tops[id] }

    func update(_ report: Report, id: AnyHashable) {
        tops[id] = report.top
        order[id] = report.order
        if report.notScrolledOff {
            notScrolledOff[report.inColumns, default: []].insert(id)
        } else {
            notScrolledOff[report.inColumns]?.remove(id)
        }
    }

    /// Forgets blocks that have left the page.
    func keep(only ids: [AnyHashable]) {
        let kept = Set(ids)
        tops = tops.filter { kept.contains($0.key) }
        order = order.filter { kept.contains($0.key) }
        notScrolledOff = notScrolledOff.mapValues { $0.intersection(kept) }
        if let carried, !kept.contains(carried.id) { self.carried = nil }
    }

    func carry(_ id: AnyHashable?, landedAt offset: CGFloat = 0) {
        carried = id.map { ($0, offset) }
    }

    /// The block to bring to the top when the page leaves a layout. While the scroll
    /// view is still where the last restore left it, that's the block carried over from
    /// the layout before, so folding and unfolding come back to the same place. Once
    /// the reader has moved the page, by any means, it's the topmost block they can
    /// see. Nil when that is the first block: the page is at its top and stays put.
    func anchor(leaving inColumns: Bool, offset: CGFloat) -> AnyHashable? {
        if let carried, abs(offset - carried.offset) <= 1, tops[carried.id] != nil {
            return carried.id
        }
        let topmost = notScrolledOff[inColumns]?
            .compactMap { id in order[id].map { (id: id, order: $0) } }
            .min { $0.order < $1.order }
        guard let topmost, topmost.order > 0 else { return nil }
        return topmost.id
    }
}

/// The two columns' places across the page, in its own coordinates. The trailing
/// column runs from `trailingX` to the page's trailing edge.
private struct FoldColumnSplit: Equatable {
    var leadingWidth: CGFloat
    var trailingX: CGFloat

    /// A column narrower than this is worse than one column across the fold.
    private static let narrowest: CGFloat = 280

    fileprivate init?(foldMinX: CGFloat, foldMaxX: CGFloat, width: CGFloat, gutter: CGFloat) {
        guard foldMaxX > 0, foldMinX < width else { return nil }
        leadingWidth = foldMinX - gutter
        trailingX = foldMaxX + gutter
        guard leadingWidth >= Self.narrowest, width - trailingX >= Self.narrowest else { return nil }
    }
}

private func gap(before index: Int, _ subviews: LayoutSubviews, spacing: CGFloat) -> CGFloat {
    subviews[index][FoldColumnSpacingKey.self] ?? spacing
}

/// A proposed width that a layout can lay out to: nil for none, or for an infinite one.
private func finiteWidth(_ proposal: ProposedViewSize) -> CGFloat? {
    proposal.width.flatMap { $0.isFinite ? $0 : nil }
}

/// The widest block at its ideal size.
private func idealWidth(_ subviews: LayoutSubviews) -> CGFloat {
    subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
}

/// One column, the way `VStack(alignment: .leading)` stacks it, with each block's
/// `foldColumnSpacing` above it.
private struct SingleColumnLayout: Layout {
    let spacing: CGFloat

    struct Plan {
        var width: CGFloat?
        var heights: [CGFloat]
        var height: CGFloat
    }

    func makeCache(subviews: Subviews) -> Plan? { nil }

    func updateCache(_ cache: inout Plan?, subviews: Subviews) { cache = nil }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Plan?) -> CGSize {
        let width = finiteWidth(proposal)
        let plan = plan(width: width, subviews, cache: &cache)
        return CGSize(width: width ?? idealWidth(subviews), height: plan.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Plan?) {
        let plan = plan(width: bounds.width, subviews, cache: &cache)
        let child = ProposedViewSize(width: bounds.width, height: nil)
        var y = bounds.minY
        for index in subviews.indices {
            if index > 0 { y += gap(before: index, subviews, spacing: spacing) }
            subviews[index].place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: child)
            y += plan.heights[index]
        }
    }

    private func plan(width: CGFloat?, _ subviews: Subviews, cache: inout Plan?) -> Plan {
        if let cache, cache.width == width { return cache }
        let child = ProposedViewSize(width: width, height: nil)
        let heights = subviews.map { $0.sizeThatFits(child).height }
        let gaps = subviews.indices.dropFirst().reduce(0) { $0 + gap(before: $1, subviews, spacing: spacing) }
        let plan = Plan(width: width, heights: heights, height: heights.reduce(0, +) + gaps)
        cache = plan
        return plan
    }
}

/// Stacks blocks in two columns. The blocks before the break go in the leading column,
/// the rest in the trailing one.
private struct FoldColumnsLayout: Layout {
    let split: FoldColumnSplit
    let spacing: CGFloat

    /// How much shorter another break must make the page before the blocks move to it,
    /// so a block doesn't hop between columns when a number changes.
    private static let stickiness: CGFloat = 24

    struct Plan {
        var width: CGFloat
        var breakIndex: Int
        var height: CGFloat
        var leadingHeights: [CGFloat]
        var trailingHeights: [CGFloat]
    }

    struct Cache {
        var plan: Plan?
        /// The break in use, kept when blocks come and go above or below it. Nil before
        /// the first plan.
        var breakChoice: Break?
    }

    /// Where the trailing column starts, by the view id of its first block, so it follows
    /// that block rather than an index.
    enum Break: Equatable {
        /// Every block is in the leading column.
        case allLeading
        case before(AnyHashable?)
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache.plan = nil }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let width = finiteWidth(proposal) ?? split.trailingX + idealWidth(subviews)
        let plan = plan(width: width, subviews, cache: &cache)
        return CGSize(width: width, height: plan.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let plan = plan(width: bounds.width, subviews, cache: &cache)
        let leading = ProposedViewSize(width: split.leadingWidth, height: nil)
        let trailing = ProposedViewSize(width: trailingWidth(bounds.width), height: nil)
        var y = bounds.minY
        for index in 0..<plan.breakIndex {
            if index > 0 { y += gap(before: index, subviews, spacing: spacing) }
            subviews[index].place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: leading)
            y += plan.leadingHeights[index]
        }
        y = bounds.minY
        for index in plan.breakIndex..<subviews.count {
            if index > plan.breakIndex { y += gap(before: index, subviews, spacing: spacing) }
            subviews[index].place(at: CGPoint(x: bounds.minX + split.trailingX, y: y), anchor: .topLeading,
                                  proposal: trailing)
            y += plan.trailingHeights[index]
        }
    }

    private func trailingWidth(_ width: CGFloat) -> CGFloat {
        max(width - split.trailingX, 0)
    }

    /// Picks the allowed break that leaves the taller column shortest. With no allowed
    /// break, or when one column is shortest anyway, everything stays in the first. The
    /// break in use stays unless another is shorter by more than `stickiness`.
    private func plan(width: CGFloat, _ subviews: Subviews, cache: inout Cache) -> Plan {
        if let plan = cache.plan, plan.width == width { return plan }
        let leading = subviews.map { $0.sizeThatFits(ProposedViewSize(width: split.leadingWidth, height: nil)).height }
        let trailingProposal = ProposedViewSize(width: trailingWidth(width), height: nil)
        let trailing = subviews.map { $0.sizeThatFits(trailingProposal).height }
        func height(_ heights: [CGFloat], _ range: Range<Int>) -> CGFloat {
            range.reduce(0) { total, index in
                total + heights[index] + (index > range.lowerBound ? gap(before: index, subviews, spacing: spacing) : 0)
            }
        }
        func tallest(_ breakIndex: Int) -> CGFloat {
            max(height(leading, 0..<breakIndex), height(trailing, breakIndex..<subviews.count))
        }
        // `subviews.count` is no break: every block in the leading column.
        var breaks = [subviews.count]
        breaks += subviews.indices.filter { $0 > 0 && subviews[$0][FoldColumnBreakKey.self] }
        var best = breaks[0]
        for index in breaks.dropFirst() where tallest(index) < tallest(best) { best = index }
        let current: Int? = switch cache.breakChoice {
        case nil: nil
        case .allLeading: subviews.count
        case .before(let id): subviews.indices.first { subviews[$0][FoldColumnBlockKey.self] == id }
        }
        if let current, breaks.contains(current), tallest(current) <= tallest(best) + Self.stickiness {
            best = current
        }
        let plan = Plan(width: width, breakIndex: best, height: tallest(best),
                        leadingHeights: leading, trailingHeights: trailing)
        let choice: Break = best < subviews.count ? .before(subviews[best][FoldColumnBlockKey.self]) : .allLeading
        cache = Cache(plan: plan, breakChoice: choice)
        return plan
    }
}
