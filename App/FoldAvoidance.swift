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
