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

/// A page that turns into two columns, one on each side of the fold, while the
/// iPhone Duo is half-open like a book. Everywhere else, the Duo flat or closed and
/// every other iPhone included, it shows `single` untouched.
///
/// `columns` gives the same content as separate blocks. They keep their order: the
/// first column takes blocks from the top, the second takes the rest, and the second
/// column starts at the block marked `foldColumnBreak()` that leaves the taller column
/// shortest. Each column runs from its edge of the container to `gutter` short
/// of the fold, so the container's own margin is the outer one. VoiceOver reads the
/// first column, then the second.
struct FoldColumns<Single: View, Columns: View>: View {
    var spacing: CGFloat = 24
    var gutter: CGFloat = 16
    // Closures, so only the layout on screen is built.
    @ViewBuilder var single: () -> Single
    @ViewBuilder var columns: () -> Columns

    var body: some View {
        if #available(iOS 27.1, *) {
            FoldColumnsSwitch(spacing: spacing, gutter: gutter, single: single, columns: columns)
        } else {
            single()
        }
    }
}

@available(iOS 27.1, *)
private struct FoldColumnsSwitch<Single: View, Columns: View>: View {
    let spacing: CGFloat
    let gutter: CGFloat
    let single: () -> Single
    let columns: () -> Columns
    @Environment(\.toolbarVerticalEdge) private var verticalEdge
    @State private var split: ColumnSplit?

    var body: some View {
        Group {
            // Gated on the vertical-bar signal too, so no other iPhone can take this path.
            if verticalEdge != nil, let split {
                Group(subviews: columns()) { blocks in
                    FoldColumnsLayout(split: split, spacing: spacing) {
                        ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                            block
                                // VoiceOver goes by position, which would zigzag between the
                                // columns. Each block is ranked by its order instead.
                                .accessibilityElement(children: .contain)
                                .accessibilitySortPriority(Double(blocks.count - index))
                                .layoutValue(key: FoldColumnSpacingKey.self, value: block.containerValues.foldColumnSpacing)
                                .layoutValue(key: FoldColumnBreakKey.self, value: block.containerValues.foldColumnBreak)
                        }
                    }
                }
            } else {
                single()
            }
        }
        // The box is measured, not the layout inside it, so switching can't change the result.
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: ColumnSplit?.self) { proxy in
            ColumnSplit(in: proxy, gutter: gutter)
        } action: { split = $0 }
    }
}

/// The two columns' places across the container, in its own coordinates.
private struct ColumnSplit: Equatable {
    var leadingWidth: CGFloat
    var trailingX: CGFloat
    var trailingWidth: CGFloat

    /// A column narrower than this is worse than one column across the fold.
    private static let narrowest: CGFloat = 280

    @available(iOS 27.1, *)
    init?(in proxy: GeometryProxy, gutter: CGFloat) {
        guard let fold = FoldSpan.vertical(in: proxy) else { return nil }
        leadingWidth = fold.minX - gutter
        trailingX = fold.maxX + gutter
        trailingWidth = proxy.size.width - trailingX
        guard leadingWidth >= Self.narrowest, trailingWidth >= Self.narrowest else { return nil }
    }
}

/// Stacks blocks in two columns. The first `breakIndex` blocks go in the leading
/// column, the rest in the trailing one.
private struct FoldColumnsLayout: Layout {
    let split: ColumnSplit
    let spacing: CGFloat

    struct Plan {
        var breakIndex: Int
        var height: CGFloat
    }

    func makeCache(subviews: Subviews) -> Plan? { nil }

    func updateCache(_ cache: inout Plan?, subviews: Subviews) { cache = nil }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Plan?) -> CGSize {
        let plan = plan(subviews, cache: &cache)
        return CGSize(width: proposal.width ?? split.trailingX + split.trailingWidth, height: plan.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Plan?) {
        let plan = plan(subviews, cache: &cache)
        let leading = ProposedViewSize(width: split.leadingWidth, height: nil)
        let trailing = ProposedViewSize(width: split.trailingWidth, height: nil)
        var y = bounds.minY
        for index in 0..<plan.breakIndex {
            if index > 0 { y += gap(before: index, subviews) }
            subviews[index].place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: leading)
            y += subviews[index].sizeThatFits(leading).height
        }
        y = bounds.minY
        for index in plan.breakIndex..<subviews.count {
            if index > plan.breakIndex { y += gap(before: index, subviews) }
            subviews[index].place(at: CGPoint(x: bounds.minX + split.trailingX, y: y), anchor: .topLeading,
                                  proposal: trailing)
            y += subviews[index].sizeThatFits(trailing).height
        }
    }

    private func gap(before index: Int, _ subviews: Subviews) -> CGFloat {
        subviews[index][FoldColumnSpacingKey.self] ?? spacing
    }

    /// Picks the allowed break that leaves the taller column shortest. With no allowed
    /// break, or when one column is shortest anyway, everything stays in the first.
    private func plan(_ subviews: Subviews, cache: inout Plan?) -> Plan {
        if let cache { return cache }
        let leading = subviews.map { $0.sizeThatFits(ProposedViewSize(width: split.leadingWidth, height: nil)).height }
        let trailing = subviews.map { $0.sizeThatFits(ProposedViewSize(width: split.trailingWidth, height: nil)).height }
        func height(_ heights: [CGFloat], _ range: Range<Int>) -> CGFloat {
            range.reduce(0) { total, index in
                total + heights[index] + (index > range.lowerBound ? gap(before: index, subviews) : 0)
            }
        }
        var best = Plan(breakIndex: subviews.count, height: height(leading, 0..<subviews.count))
        for index in subviews.indices where index > 0 && subviews[index][FoldColumnBreakKey.self] {
            let tallest = max(height(leading, 0..<index), height(trailing, index..<subviews.count))
            if tallest < best.height { best = Plan(breakIndex: index, height: tallest) }
        }
        cache = best
        return best
    }
}
