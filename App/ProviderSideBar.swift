import SwiftUI

extension View {
    /// Puts the provider switcher where it belongs for this phone. On the iPhone Duo, where the
    /// system draws its bars in a vertical column beside the page, the providers go into that
    /// bar as toolbar items. On every other iPhone, `ProviderBar` stays pinned above the tab bar.
    @ViewBuilder
    func providerSwitcher(providers: [ProviderUsage], selection: String,
                          onSelect: @escaping (String) -> Void) -> some View {
        if #available(iOS 27.1, *) {
            modifier(ProviderSwitcher(providers: providers, selection: selection, onSelect: onSelect))
        } else {
            modifier(HorizontalProviderBar(providers: providers, selection: selection, onSelect: onSelect))
        }
    }
}

/// The ordinary iPhone's switcher: the row of logos above the tab bar.
private struct HorizontalProviderBar: ViewModifier {
    let providers: [ProviderUsage]
    let selection: String
    let onSelect: (String) -> Void

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !providers.isEmpty {
                    ProviderBar(providers: providers, selection: selection, onSelect: onSelect)
                        .fittingBesideFold(maxWidth: DuoColumn.width - 2 * DuoColumn.padding)
                        .background(Brand.ground)
                }
            }
    }
}

@available(iOS 27.1, *)
private struct ProviderSwitcher: ViewModifier {
    let providers: [ProviderUsage]
    let selection: String
    let onSelect: (String) -> Void
    @Environment(\.toolbarVerticalEdge) private var verticalEdge
    /// The height of the page the bar sits beside.
    @State private var pageHeight: CGFloat = 0

    @ViewBuilder
    func body(content: Content) -> some View {
        if verticalEdge == nil {
            content.modifier(HorizontalProviderBar(providers: providers, selection: selection, onSelect: onSelect))
        } else {
            NavigationStack {
                content
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { pageHeight = $0 }
                    .toolbarVisibility(.hidden, for: .navigationBar)
                    .toolbar {
                        if !providers.isEmpty {
                            ToolbarItem(placement: .bottomBar) {
                                ProviderColumn(providers: providers, selection: selection,
                                               maxHeight: max(pageHeight - Self.reservedHeight, 96),
                                               onSelect: onSelect)
                                    // A new height is a new item, so the bar measures it again.
                                    .id(Int(pageHeight))
                            }
                            .axisBehavior(.verticalPreferred)
                        }
                    }
            }
        }
    }

    /// What the rest of the bar takes from the page's height: the status and camera block above the
    /// providers, and the tab bar and the gaps between the bars below them.
    private static let reservedHeight: CGFloat = 310
}

/// The providers in one column, scrolling when they are too many for the height the bar leaves.
private struct ProviderColumn: View {
    let providers: [ProviderUsage]
    let selection: String
    let maxHeight: CGFloat
    let onSelect: (String) -> Void
    @ScaledMetric(relativeTo: .body) private var scaledSize: CGFloat = 44
    private var itemSize: CGFloat { min(max(scaledSize, 44), 64) }
    private let spacing: CGFloat = 4

    var body: some View {
        let natural = CGFloat(providers.count) * itemSize + CGFloat(max(providers.count - 1, 0)) * spacing
        // When the bar can't show every provider, the last slot is a More menu listing all of them,
        // so each provider stays reachable however short the bar gets.
        let overflows = natural > maxHeight
        let scrollHeight = overflows ? max(maxHeight - itemSize - spacing, itemSize) : natural
        VStack(spacing: spacing) {
            ScrollViewReader { reader in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: spacing) {
                        ForEach(Array(providers.enumerated()), id: \.element.identityKey) { index, provider in
                            ProviderColumnButton(provider: provider, number: providers.accountNumber(at: index),
                                                 isSelected: provider.identityKey == selection, size: itemSize) {
                                onSelect(provider.identityKey)
                            }
                            .id(provider.identityKey)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                // The selected provider is in view when the column appears, which includes after a
                // fold gave it a new height, and when another one is picked.
                .onChange(of: selection, initial: true) { _, key in
                    reader.scrollTo(key, anchor: .center)
                }
            }
            .frame(width: itemSize, height: scrollHeight)
            if overflows {
                Menu {
                    ForEach(Array(providers.enumerated()), id: \.element.identityKey) { index, provider in
                        Button {
                            onSelect(provider.identityKey)
                        } label: {
                            if provider.identityKey == selection {
                                Label(provider.barAccessibilityLabel(number: providers.accountNumber(at: index)),
                                      systemImage: "checkmark")
                            } else {
                                Text(provider.barAccessibilityLabel(number: providers.accountNumber(at: index)))
                            }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Brand.ink)
                        .frame(width: itemSize, height: itemSize)
                        .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .accessibilityLabel("More providers")
            }
        }
        .frame(width: itemSize)
    }
}

/// One provider as a button in the side bar: its logo, on an amber square when selected.
private struct ProviderColumnButton: View {
    let provider: ProviderUsage
    let number: Int?
    let isSelected: Bool
    let size: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ProviderBarGlyph(provider: provider, number: number, isSelected: isSelected, size: size,
                             drawsSquare: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(provider.barAccessibilityLabel(number: number))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
