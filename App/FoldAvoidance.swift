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

/// Where the iPhone Duo's fold and a `FoldColumns` page lie across the scroll view that
/// holds the page. Keep it in state above any `.id` that resets the page, so a new
/// page draws its two columns on its first frame.
struct FoldColumnsGeometry: Equatable {
    /// The active vertical fold, in the scroll view's coordinates.
    fileprivate var fold: FoldSpan?
    /// The page's left edge and width, in the scroll view's coordinates.
    fileprivate var pageMinX: CGFloat?
    fileprivate var pageWidth: CGFloat = 0
    fileprivate let scrolling = ScrollTracker()

    fileprivate static let space = "FoldColumns.scrollView"

    init() {}

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.fold == rhs.fold && lhs.pageMinX == rhs.pageMinX && lhs.pageWidth == rhs.pageWidth
    }

    fileprivate func split(gutter: CGFloat) -> FoldColumnSplit? {
        guard let fold, let pageMinX else { return nil }
        return FoldColumnSplit(foldMinX: fold.minX - pageMinX, foldMaxX: fold.maxX - pageMinX,
                               width: pageWidth, gutter: gutter)
    }
}

/// The scroll view's offset and how often the reader has scrolled it. A class, so
/// scrolling updates it without redrawing anything.
private final class ScrollTracker {
    var offset: CGFloat = 0
    var interactions = 0
}

extension View {
    /// Measures the fold across this scroll view for the `FoldColumns` page inside it,
    /// and lets the page scroll it back to the reader's place after a fold. The scroll
    /// view is measured, not the page, because the page moves off screen while it
    /// scrolls and changes height when it splits, and the fold must still be found.
    @ViewBuilder
    func measuringFoldColumns(_ geometry: Binding<FoldColumnsGeometry>) -> some View {
        if #available(iOS 27.1, *) {
            modifier(FoldColumnsScrolling(geometry: geometry))
        } else {
            self
        }
    }
}

@available(iOS 27.1, *)
private struct FoldColumnsScrolling: ViewModifier {
    @Binding var geometry: FoldColumnsGeometry
    @Environment(\.toolbarVerticalEdge) private var verticalEdge
    @State private var position = ScrollPosition()

    func body(content: Content) -> some View {
        // Only the Duo, where the vertical-bar signal is set in every pose, gets any of
        // this, so other iPhones keep their scroll view untouched.
        if verticalEdge != nil {
            content
                .scrollPosition($position)
                .environment(\.foldColumnsScroll, FoldColumnsScroll { distance in
                    position.scrollTo(y: geometry.scrolling.offset + distance)
                })
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, offset in
                    geometry.scrolling.offset = offset
                }
                .onScrollPhaseChange { _, phase in
                    if phase == .interacting { geometry.scrolling.interactions += 1 }
                }
                .coordinateSpace(.named(FoldColumnsGeometry.space))
                .onGeometryChange(for: FoldSpan?.self) { FoldSpan.vertical(in: $0) } action: {
                    geometry.fold = $0
                }
        } else {
            content
        }
    }
}

/// Scrolls the scroll view that holds a `FoldColumns` page.
private struct FoldColumnsScroll {
    /// Moves the content up by a distance, or down when the distance is negative.
    let by: (CGFloat) -> Void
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
/// Put the page in a `ScrollView` that has `measuringFoldColumns(_:)` with the same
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
                    block
                        // VoiceOver goes by position, which would zigzag between the
                        // columns. Each block is ranked by its order instead.
                        .accessibilityElement(children: .contain)
                        .accessibilitySortPriority(Double(blocks.count - index))
                        .onGeometryChange(for: ReadingPlace.Report.self) { proxy in
                            let frame = proxy.frame(in: .named(FoldColumnsGeometry.space))
                            return ReadingPlace.Report(inColumns: inColumns, top: frame.minY, onScreen: frame.maxY > 0)
                        } action: { report in
                            place.update(report, index: index)
                        }
                        .layoutValue(key: FoldColumnSpacingKey.self, value: block.containerValues.foldColumnSpacing)
                        .layoutValue(key: FoldColumnBreakKey.self, value: block.containerValues.foldColumnBreak)
                }
            }
            // The sort priorities compete only inside the page.
            .accessibilityElement(children: .contain)
        }
        .onChange(of: inColumns) { wasInColumns, _ in
            // Bring the reader's block in the old layout back to the top. Scrolling by
            // its distance from the top works where scrolling to a view's id doesn't find
            // the block inside the layout.
            if let index = place.anchor(leaving: wasInColumns, scrolls: geometry.scrolling.interactions) {
                // On the next turn, once the blocks have reported their new places.
                DispatchQueue.main.async {
                    if let top = place.top(of: index) { scroll?.by(top) }
                }
            }
        }
    }
}

/// Which blocks are on screen in each layout, so the reader's place in one layout is
/// still known after the blocks have moved to the other. A plain class: scrolling
/// updates it, and nothing on screen depends on it.
private final class ReadingPlace {
    struct Report: Equatable {
        var inColumns: Bool
        /// The block's top, from the top of the scroll view.
        var top: CGFloat
        var onScreen: Bool
    }

    /// Each block's latest top, from the top of the scroll view.
    private var tops: [Int: CGFloat] = [:]
    /// The blocks on screen in each layout, by index.
    private var onScreen: [Bool: Set<Int>] = [:]
    /// The block brought to the top by the last change of layout, and the reader's scroll
    /// count then.
    private var carried: (index: Int?, scrolls: Int)?

    func top(of index: Int) -> CGFloat? { tops[index] }

    func update(_ report: Report, index: Int) {
        tops[index] = report.top
        if report.onScreen {
            onScreen[report.inColumns, default: []].insert(index)
        } else {
            onScreen[report.inColumns]?.remove(index)
        }
    }

    /// The block to bring to the top when the page leaves a layout. Until the reader
    /// scrolls, that's the block carried over from the layout before, so folding and
    /// unfolding come back to the same place. After a scroll it's the first block on
    /// screen, in reading order. Nil when the page is at its top, which stays put.
    func anchor(leaving inColumns: Bool, scrolls: Int) -> Int? {
        let index: Int?
        if let carried, carried.scrolls == scrolls {
            index = carried.index
        } else if let first = onScreen[inColumns]?.min(), first > 0 {
            index = first
        } else {
            index = nil
        }
        carried = (index, scrolls)
        return index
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
        let plan = plan(width: proposal.width, subviews, cache: &cache)
        let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        return CGSize(width: width, height: plan.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Plan?) {
        let plan = plan(width: proposal.width, subviews, cache: &cache)
        let child = ProposedViewSize(width: proposal.width, height: nil)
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

/// Stacks blocks in two columns. The first `breakIndex` blocks go in the leading
/// column, the rest in the trailing one.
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
        /// The break in use, kept when the blocks change.
        var breakIndex: Int?
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache.plan = nil }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let width = proposal.width ?? split.trailingX + split.leadingWidth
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
        var breaks = [subviews.count]
        breaks += subviews.indices.filter { $0 > 0 && subviews[$0][FoldColumnBreakKey.self] }
        var best = breaks[0]
        for index in breaks.dropFirst() where tallest(index) < tallest(best) { best = index }
        if let current = cache.breakIndex, breaks.contains(current),
           tallest(current) <= tallest(best) + Self.stickiness {
            best = current
        }
        let plan = Plan(width: width, breakIndex: best, height: tallest(best),
                        leadingHeights: leading, trailingHeights: trailing)
        cache = Cache(plan: plan, breakIndex: best)
        return plan
    }
}
