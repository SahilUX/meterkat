import SwiftUI

// MARK: - Provider bar

/// One ink logo per provider account on a solid ground strip, pinned above
/// the iPhone's tab bar. The selected provider's logo sits on an amber rounded
/// square. Pressing the bar and sliding the finger across it moves that square
/// along, with a tick for each logo, and lifting selects the one under the
/// finger. A provider with several accounts shows a number on each logo.
///
/// Only the iPhone app uses this; the Mac window shows every provider at once.
struct ProviderBar: View {
    let providers: [ProviderUsage]
    let selection: String
    let onSelect: (String) -> Void

    /// Where the finger is along the bar while it's pressed.
    @State private var dragX: CGFloat?

    #if os(iOS)
    @ScaledMetric(relativeTo: .body) private var scaledSize: CGFloat = 44
    /// 44 pt targets, growing with text size up to a point so the row still scrolls sensibly.
    private var itemSize: CGFloat { min(max(scaledSize, 44), 64) }
    #else
    private let itemSize: CGFloat = 34
    #endif
    private let spacing: CGFloat = 4

    private var selectedIndex: Int? {
        providers.firstIndex { $0.identityKey == selection }
    }

    /// The logo under the finger while pressed, else the selected one.
    private var focusedIndex: Int? {
        dragX.map(index(at:)) ?? selectedIndex
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(scrubs: true)
            // Too many accounts for the width: scroll, and tap to pick.
            ScrollView(.horizontal, showsIndicators: false) { row(scrubs: false) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(Brand.ground)
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: focusedIndex)
        #endif
    }

    private func row(scrubs: Bool) -> some View {
        let width = CGFloat(providers.count) * itemSize + CGFloat(max(providers.count - 1, 0)) * spacing
        return HStack(spacing: spacing) {
            ForEach(Array(providers.enumerated()), id: \.element.identityKey) { index, provider in
                ProviderBarItem(provider: provider, number: accountNumber(at: index),
                                isSelected: index == focusedIndex, size: itemSize)
                    .onTapGesture { select(index) }
                    .accessibilityAction { select(index) }
            }
        }
        .frame(width: width, height: itemSize)
        .background(alignment: .leading) { square }
        .contentShape(Rectangle())
        .gesture(scrubs ? scrub : nil)
    }

    /// The amber rounded square behind the focused logo.
    @ViewBuilder
    private var square: some View {
        if let index = focusedIndex {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Brand.amber)
                .frame(width: itemSize, height: itemSize)
                .offset(x: CGFloat(index) * (itemSize + spacing))
                .animation(.spring(response: 0.3, dampingFraction: 0.8), value: index)
        }
    }

    private var scrub: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { dragX = $0.location.x }
            .onEnded { value in
                select(index(at: value.location.x))
                dragX = nil
            }
    }

    private func index(at x: CGFloat) -> Int {
        let position = x / (itemSize + spacing)
        return min(max(Int(position.rounded(.down)), 0), providers.count - 1)
    }

    private func select(_ index: Int) {
        guard providers.indices.contains(index) else { return }
        onSelect(providers[index].identityKey)
    }

    /// 1, 2, 3… among the accounts of this one's provider; nil when it has only one.
    private func accountNumber(at index: Int) -> Int? {
        let id = providers[index].id
        guard providers.filter({ $0.id == id }).count > 1 else { return nil }
        return providers[...index].filter { $0.id == id }.count
    }
}

private struct ProviderBarItem: View {
    let provider: ProviderUsage
    let number: Int?
    let isSelected: Bool
    let size: CGFloat

    private var hasProblem: Bool { !provider.isOK && !provider.isNoPlan }

    var body: some View {
        ProviderLogo(providerID: provider.id)
            // White on amber is forbidden, so the selected logo is the dark ink in both appearances.
            .foregroundStyle(isSelected ? Brand.onAmber : Brand.ink)
            .frame(width: size * 0.5, height: size * 0.5)
            .frame(width: size, height: size)
            .overlay(alignment: .topTrailing) {
                if let number {
                    Text("\(number)")
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? Color.white : Brand.ground)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(isSelected ? Brand.onAmber : Brand.ink, in: Circle())
                        .padding(2)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if hasProblem {
                    // Amber with an ink ring, like the graph's "now" point.
                    Circle()
                        .fill(Brand.amber)
                        .frame(width: 9, height: 9)
                        .overlay(Circle().strokeBorder(Brand.onAmber, lineWidth: 2))
                        .padding(4)
                }
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var accessibilityLabel: String {
        var parts = [provider.name]
        if let number { parts.append("account \(number)") }
        if let account = provider.account { parts.append(account) }
        if hasProblem { parts.append("needs attention") }
        return parts.joined(separator: ", ")
    }
}
