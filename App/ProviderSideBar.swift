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
    /// The height the side bar has free for the provider column, measured from the bar's layout
    /// region. Nil until the first measurement, and kept when a later one can't be taken.
    @State private var measuredHeight: CGFloat?
    /// The height of the page the bar sits beside, for the estimate used before any measurement.
    @State private var pageHeight: CGFloat = 0

    /// What the rest of the bar takes from the page's height (the status and camera block above the
    /// providers, the tabs below them), for the estimate used until the bar has been measured.
    private static let estimatedReserve: CGFloat = 310
    private static let estimatedMinimum: CGFloat = 96

    /// The column's height: the measurement, or a safe estimate before there is one. Never zero, so
    /// the switcher is always in the bar while there are providers.
    private var columnHeight: CGFloat {
        measuredHeight ?? max(pageHeight - Self.estimatedReserve, Self.estimatedMinimum)
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if let verticalEdge {
            NavigationStack {
                content
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { pageHeight = $0 }
                    .background {
                        SideBarSpaceReader(edge: verticalEdge) { measuredHeight = $0 }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    .toolbarVisibility(.hidden, for: .navigationBar)
                    .toolbar {
                        if !providers.isEmpty {
                            // A new height is a new item, so the bar measures it again rather than
                            // keeping a taller one from the other display in its overflow menu.
                            ToolbarItem(id: "providers-\(Int(columnHeight))", placement: .bottomBar) {
                                ProviderColumn(providers: providers, selection: selection,
                                               maxHeight: columnHeight, onSelect: onSelect)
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
    /// the status bar above it grows for a call or a recording. Only a trigger: its own frame isn't
    /// the region's. On the iPhone Duo simulator it sat 24 pt above the guide's `layoutFrame`, and
    /// went to zero after a fold while the guide stayed right, so the region is read from the guide.
    private let tracker = RegionTracker()
    private var trackerConstraints: [NSLayoutConstraint] = []
    /// The region the tracker's constraints were last re-activated for, so a tracker that stays the
    /// wrong size is retried once per region and not on every layout.
    private var repinnedRegion: CGRect = .null
    /// The window's bar region guide, asked for once per window and edge rather than on every layout.
    private weak var guide: UILayoutGuide?
    private weak var tabBar: UITabBar?
    /// The last region and tab count measured. The tabs are looked for again only when one of them
    /// changes, so adding the provider item, which lays the bar out again, starts no new measurement.
    /// The item doesn't move the tabs either: on the iPhone Duo simulator (iOS 27.2, 2026-12-05) the
    /// tabs' top was y 544 closed and 535 open both with and without the provider item.
    private var measuredRegion: CGRect = .null
    private var measuredTabCount = -1
    private var reported: CGFloat?
    /// Where the tab bar was last not found, so the search for it, which walks the window's views,
    /// isn't repeated on every layout. A miss expires, so a tab bar that arrives late is still found.
    private var tabSearch = TabSearchMemo()

    /// What the system adds around the provider group in the bar: the group's own padding and the
    /// space between it and the tabs. Measured on the iPhone Duo simulator: a column more than about
    /// 24 pt shorter than the room above the tabs moves into the bar's overflow menu.
    private static let overhead: CGFloat = 32
    /// Height of one tab in the side bar, from one tab's top to the next one's. Measured on the
    /// iPhone Duo simulator (iOS 27.2, 2026-12-05): 50 pt closed (tabs at y 544 and 594, region
    /// 174–644) and open (535 and 585, region 124–635). The tabs hang 8 pt below the region's foot.
    private static let tabPitch: CGFloat = 50
    /// Extra room the fallback leaves, so a column sized without finding the tabs errs short: with
    /// it, the fallback bottom lands 16 pt above the first tab, closed and open.
    private static let tabsMargin: CGFloat = 16

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        tracker.isHidden = true
        tracker.translatesAutoresizingMaskIntoConstraints = false
        tracker.onLayout = { [weak self] in self?.measure() }
        addSubview(tracker)
        // The floor under the column follows the text size, so measure again when it changes.
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: SideBarSpaceView, _) in
            view.measuredRegion = .null
            view.setNeedsLayout()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        tabSearch.reset()
        pinTracker()
    }

    private func pinTracker() {
        NSLayoutConstraint.deactivate(trackerConstraints)
        trackerConstraints = []
        guide = nil
        measuredRegion = .null
        repinnedRegion = .null
        guard let window else { return }
        let guide = window.layoutGuide(for: .bar(onEdge: edge, extent: 84))
        self.guide = guide
        trackerConstraints = [
            tracker.topAnchor.constraint(equalTo: guide.topAnchor),
            tracker.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
            tracker.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            tracker.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
        ]
        NSLayoutConstraint.activate(trackerConstraints)
    }

    /// After a fold the tracker can be left zero-sized while the guide is right, and a tracker that
    /// doesn't lay out again never signals a status bar change (a call or a recording). Activating
    /// its constraints afresh gives it its size back. Once per region, so a tracker that can't
    /// match the region doesn't set off a layout on every pass. Measuring can run inside the
    /// tracker's own layout pass, where changing constraints isn't allowed, so the change is
    /// made on the next turn of the run loop.
    private func repinTrackerIfSizeDiffers(from region: CGRect) {
        guard !trackerConstraints.isEmpty, tracker.frame.size != region.size,
              repinnedRegion != region else { return }
        repinnedRegion = region
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil else { return }
            NSLayoutConstraint.deactivate(self.trackerConstraints)
            NSLayoutConstraint.activate(self.trackerConstraints)
            self.setNeedsLayout()
        }
    }

    /// The smallest column reported: one item, the More menu on its own, at the item size the
    /// current text size gives. A taller floor would report a column the bar can't hold.
    private var minimumHeight: CGFloat {
        let scaled = UIFontMetrics(forTextStyle: .body)
            .scaledValue(for: SideBarColumnLayout.itemSizeRange.lowerBound, compatibleWith: traitCollection)
        return SideBarColumnLayout.minimumHeight(scaled: scaled)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        measure()
    }

    private func measure() {
        guard let window else { return }
        if guide?.owningView !== window { pinTracker() }
        guard let guide else { return }
        // In the window's coordinates, since the window owns the guide.
        let region = guide.layoutFrame
        // No region (the status bar hidden, or not laid out yet): keep the last height, or the
        // estimate the switcher starts with.
        guard region.height > 0 else { return }
        repinTrackerIfSizeDiffers(from: region)
        // A tab bar that reports no items is as unknown as none, so zero reads as the fallback too.
        let tabCount = SideBarColumnLayout.tabCount(
            reported: currentTabBar(in: window, region: region)?.items?.count)
        guard region != measuredRegion || tabCount != measuredTabCount else { return }
        measuredRegion = region
        measuredTabCount = tabCount
        report(region: region, tabCount: tabCount, in: window)
        // The tabs can settle a moment after the region, as after a fold (3 pt on the next turn of
        // the run loop when opening the Duo simulator): look again then, and once more later.
        for delay in [0, 0.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, let window = self.window, self.measuredRegion == region,
                      self.measuredTabCount == tabCount else { return }
                self.report(region: region, tabCount: tabCount, in: window, retriesSearch: true)
            }
        }
    }

    private func report(region: CGRect, tabCount: Int, in window: UIWindow, retriesSearch: Bool = false) {
        // The tabs' height times their number, and a margin, keeps the column clear of them even
        // when the tabs can't be found. Finding them only refines that.
        let fallbackBottom = region.maxY - CGFloat(tabCount) * Self.tabPitch - Self.tabsMargin
        let found = Self.tabsTop(in: window, tabBar: currentTabBar(in: window, region: region, retry: retriesSearch),
                                 within: region)
        #if DEBUG
        if found == nil {
            NSLog("Meterkat side bar: no tabs found in %@; using the fallback bottom %.1f",
                  NSCoder.string(for: region), fallbackBottom)
        }
        #endif
        let bottom = found ?? fallbackBottom
        let free = max((bottom - region.minY - Self.overhead).rounded(.down), minimumHeight)
        guard free != reported else { return }
        reported = free
        let onChange = onChange
        DispatchQueue.main.async { onChange?(free) }
    }

    /// The window's tab bar. Looking for it walks the window's views, so a miss is remembered for a
    /// short while per window and region; `retry` looks regardless, for a pass made after the tabs
    /// have had time to settle. A bar found with no items or titles yet is still returned: its
    /// items are read again on every pass, so it is picked up as soon as they exist.
    private func currentTabBar(in window: UIWindow, region: CGRect, retry: Bool = false) -> UITabBar? {
        if let tabBar, tabBar.window === window { return tabBar }
        let key = TabSearchMemo.Key(window: ObjectIdentifier(window), region: region)
        let now = ProcessInfo.processInfo.systemUptime
        guard tabSearch.shouldSearch(key, now: now, retry: retry) else { return nil }
        tabBar = Self.first(UITabBar.self, in: window)
        tabSearch.record(found: tabBar != nil, for: key, now: now)
        return tabBar
    }

    /// The top of the tab buttons in the side bar, found by the tab bar items' titles.
    private static func tabsTop(in window: UIWindow, tabBar: UITabBar?, within region: CGRect) -> CGFloat? {
        guard let tabBar else { return nil }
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
    private var itemSize: CGFloat { SideBarColumnLayout.itemSize(scaled: scaledSize) }
    private let spacing: CGFloat = 4

    var body: some View {
        let natural = CGFloat(providers.count) * itemSize + CGFloat(max(providers.count - 1, 0)) * spacing
        // When the bar can't show every provider, the last slot is a More menu listing all of them,
        // so each provider stays reachable however short the bar gets.
        // One provider always shows as its own button: a menu of one would only hide it.
        let overflows = providers.count > 1 && natural > maxHeight
        // Too short for a scrolling slot as well as the menu: the menu alone, one button high, so the
        // item is never taller than the bar allows and never pushed into the bar's overflow.
        let showsScroll = !overflows || maxHeight >= 2 * itemSize + spacing
        let scrollHeight = overflows ? maxHeight - itemSize - spacing : natural
        VStack(spacing: spacing) {
            if showsScroll {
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
            }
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
