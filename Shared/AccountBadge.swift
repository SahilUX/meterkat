import SwiftUI

/// The number that tells a provider's accounts apart: 1, 2, 3… in a filled circle, which grows
/// into a capsule for two digits. The iPhone's provider bar and the Mac app draw the same one.
/// Show it only for a provider with several accounts (`ProviderUsage.accountNumber`).
struct AccountBadge: View {
    let number: Int
    var size: CGFloat = 16
    /// The number's size in points. Nil follows the text size, as in the iPhone's provider bar.
    var fontSize: CGFloat?
    /// On the amber square of the selected provider, where the dark ink stays dark in both appearances.
    var onAmber = false

    var body: some View {
        RoundAtLeast(side: size) {
            Text("\(number)")
                .font(fontSize.map { .system(size: $0, weight: .bold) } ?? .caption2.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(onAmber ? Color.white : Brand.ground)
                .padding(.horizontal, number > 9 ? 3 : 0)
        }
        .background(onAmber ? Brand.onAmber : Brand.ink, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("account \(number)")
    }
}

/// At least `side` in both directions and never taller than wide, so the badge stays round when large
/// text outgrows it.
private struct RoundAtLeast: Layout {
    let side: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let content = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        let height = max(content.height, side)
        return CGSize(width: max(content.width, height), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: .unspecified)
    }
}
