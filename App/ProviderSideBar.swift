import SwiftUI
import UIKit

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
    /// The height the side bar has free for the provider column, measured from the bar's layout region.
    @State private var freeHeight: CGFloat = 0

    @ViewBuilder
    func body(content: Content) -> some View {
        if let verticalEdge {
            NavigationStack {
                content
                    .background {
                        SideBarSpaceReader(edge: verticalEdge) { freeHeight = $0 }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    .toolbarVisibility(.hidden, for: .navigationBar)
                    .toolbar {
                        if !providers.isEmpty, freeHeight > 0 {
                            // A new height is a new item, so the bar measures it again rather than
                            // keeping a taller one from the other display in its overflow menu.
                            ToolbarItem(id: "providers-\(Int(freeHeight))", placement: .bottomBar) {
                                ProviderColumn(providers: providers, selection: selection,
                                               maxHeight: freeHeight, onSelect: onSelect)
                                    .id(Int(freeHeight))
                            }
                            .axisBehavior(.verticalPreferred)
                        }
                    }
            }
        } else {
            content.modifier(HorizontalProviderBar(providers: providers, selection: selection, onSelect: onSelect))
        }
    }
}

/// Reports how tall the provider column in the iPhone Duo's side bar can be: the bar's layout region
/// (which starts under whatever the status bar shows, and moves when that changes) less the tab bar
/// at its foot. Measured with UIKit because a `GeometryReader` inside the toolbar item has no size.
@available(iOS 27.1, *)
private struct SideBarSpaceReader: UIViewRepresentable {
    let edge: HorizontalEdge
    let onChange: (CGFloat) -> Void

    func makeUIView(context: Context) -> SideBarSpaceView { SideBarSpaceView() }

    func updateUIView(_ view: SideBarSpaceView, context: Context) {
        view.onChange = onChange
        view.edge = edge == .leading ? .leading : .trailing
    }
}

@available(iOS 27.1, *)
private final class SideBarSpaceView: UIView {
    var onChange: ((CGFloat) -> Void)?
    var edge: NSDirectionalRectEdge = .trailing {
        didSet { if edge != oldValue { pinTracker() } }
    }
    /// Pinned to the window's bar region, so its layout runs whenever the region moves, such as when
    /// the status bar above it grows for a call or a recording.
    private let tracker = RegionTracker()
    private var trackerConstraints: [NSLayoutConstraint] = []
    private var reported: CGFloat = -1
    /// What the system adds around the provider group in the bar: the group's own padding and the
    /// space between it and the tabs. Measured on the iPhone Duo simulator: a column more than about
    /// 24 pt shorter than the room above the tabs moves into the bar's overflow menu.
    private let overhead: CGFloat = 32

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        tracker.isHidden = true
        tracker.translatesAutoresizingMaskIntoConstraints = false
        tracker.onLayout = { [weak self] in self?.measure() }
        addSubview(tracker)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        pinTracker()
    }

    private func pinTracker() {
        NSLayoutConstraint.deactivate(trackerConstraints)
        trackerConstraints = []
        guard let window else { return }
        let guide = window.layoutGuide(for: .bar(onEdge: edge, extent: 84))
        trackerConstraints = [
            tracker.topAnchor.constraint(equalTo: guide.topAnchor),
            tracker.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
            tracker.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            tracker.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
        ]
        NSLayoutConstraint.activate(trackerConstraints)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        measure()
        // The tab bar may settle after this view does, as after a fold: look again once it has.
        DispatchQueue.main.async { [weak self] in self?.measure() }
    }

    private func measure() {
        guard let window else { return }
        let region = window.layoutGuide(for: .bar(onEdge: edge, extent: 84)).layoutFrame
        guard region.height > 0 else { return }
        // The tabs share the column below the providers; the providers get what's above them.
        let bottom = Self.tabsTop(in: window, within: region) ?? region.maxY
        let free = (bottom - region.minY - overhead).rounded(.down)
        guard free != reported else { return }
        reported = free
        let onChange = onChange
        DispatchQueue.main.async { onChange?(max(free, 0)) }
    }

    /// The top of the tab buttons in the side bar, found by the tab bar items' titles.
    private static func tabsTop(in window: UIWindow, within region: CGRect) -> CGFloat? {
        guard let tabBar = first(UITabBar.self, in: window) else { return nil }
        let titles = Set(tabBar.items?.compactMap(\.title) ?? [])
        guard !titles.isEmpty else { return nil }
        var top: CGFloat?
        func visit(_ view: UIView) {
            guard !view.isHidden, view.alpha > 0 else { return }
            if view is UIControl, let label = view.accessibilityLabel, titles.contains(label) {
                let frame = view.convert(view.bounds, to: window)
                if frame.intersects(region), frame.minY > region.minY {
                    top = min(top ?? frame.minY, frame.minY)
                }
                return
            }
            view.subviews.forEach(visit)
        }
        visit(window)
        return top
    }

    private static func first<T: UIView>(_ type: T.Type, in view: UIView) -> T? {
        if let match = view as? T { return match }
        for sub in view.subviews {
            if let match = first(type, in: sub) { return match }
        }
        return nil
    }
}

private final class RegionTracker: UIView {
    var onLayout: (() -> Void)?
    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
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
                    // A picker, so the menu marks the selected provider and VoiceOver reads it as selected.
                    Picker("Provider", selection: Binding(get: { selection }, set: { onSelect($0) })) {
                        ForEach(Array(providers.enumerated()), id: \.element.identityKey) { index, provider in
                            Text(provider.barAccessibilityLabel(number: providers.accountNumber(at: index)))
                                .tag(provider.identityKey)
                        }
                    }
                    .pickerStyle(.inline)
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
