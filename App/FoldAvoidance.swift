import SwiftUI

// Helpers for the iPhone Duo's fold. The fold is a reserved region that is only active
// while the phone is half-open, so on every other phone and in every other pose
// these modifiers change nothing.

extension View {
    /// Moves a small control sideways, by the shorter way, so it isn't across the fold.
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

private struct FoldAvoidance: ViewModifier {
    let gap: CGFloat
    @State private var shift: CGFloat = 0

    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            // Measured after the offset, so the move doesn't change what is measured.
            content
                .offset(x: shift)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    Self.shift(for: proxy, gap: gap)
                } action: { shift = $0 }
        } else {
            content
        }
    }

    /// How far to move the view to clear the fold. Zero when there is no active fold or it isn't over the view.
    @available(iOS 27.1, *)
    private static func shift(for proxy: GeometryProxy, gap: CGFloat) -> CGFloat {
        guard let fold = proxy.reservedRegions(kind: .division).first else { return 0 }
        let width = proxy.size.width
        guard fold.frame.maxX > 0, fold.frame.minX < width else { return 0 }
        let toTheLeft = fold.frame.minX - gap - width
        let toTheRight = fold.frame.maxX + gap
        return abs(toTheLeft) <= abs(toTheRight) ? toTheLeft : toTheRight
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

    func body(content: Content) -> some View {
        let cap: CGFloat = verticalEdge == nil ? .infinity : maxWidth
        let width = min(cap, side?.width ?? .infinity)
        // The outer box is measured, so what the inner frame does can't change the result.
        let fitted = content
            .frame(maxWidth: width, alignment: side?.alignment ?? .center)
            .frame(maxWidth: .infinity, alignment: side?.alignment ?? .center)
        return fitted.onGeometryChange(for: Side?.self) { proxy in
            Self.side(for: proxy, gap: gap)
        } action: { side = $0 }
    }

    private static func side(for proxy: GeometryProxy, gap: CGFloat) -> Side? {
        guard let fold = proxy.reservedRegions(kind: .division).first else { return nil }
        let width = proxy.size.width
        guard fold.frame.maxX > 0, fold.frame.minX < width else { return nil }
        let leading = max(fold.frame.minX - gap, 0)
        let trailing = max(width - fold.frame.maxX - gap, 0)
        return leading >= trailing
            ? Side(width: leading, alignment: .leading)
            : Side(width: trailing, alignment: .trailing)
    }
}
