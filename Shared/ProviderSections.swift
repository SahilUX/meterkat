import SwiftUI

// MARK: - Provider bar

extension Array where Element == ProviderUsage {
    /// 1, 2, 3… among the accounts of this one's provider; nil when it has only one.
    func accountNumber(at index: Int) -> Int? {
        let id = self[index].id
        guard filter({ $0.id == id }).count > 1 else { return nil }
        return self[...index].filter { $0.id == id }.count
    }
}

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
    @State private var frames: [Int: CGRect] = [:]
    @State private var cancelled = false
    @State private var haptics = ChartHaptics()
    @State private var feedback = ChartFeedback()
    @Environment(\.layoutDirection) private var direction
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var viewport: CGFloat = 0
    private let clock = Timer.publish(every: 0.12, on: .main, in: .common).autoconnect()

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
        dragX.flatMap(index(at:)) ?? selectedIndex
    }

    var body: some View {
        ScrollViewReader { proxy in
            ViewThatFits(in: .horizontal) {
                row(scrubs: true)
                ScrollView(.horizontal, showsIndicators: false) {
                    row(scrubs: false)
                }
            }
            .coordinateSpace(name: "providerSlide")
            .background(GeometryReader { geometry in
                Color.clear.onAppear { viewport = geometry.size.width }
                    .onChange(of: geometry.size.width) { _, width in viewport = width }
            })
            .onPreferenceChange(ProviderFrames.self) { frames = $0; if dragX != nil { tick() } }
            .onReceive(clock) { _ in
                guard let x = dragX, !cancelled else { return }
                let edge = BarSlide.edge(at: x, width: viewport, active: true)
                guard edge != 0, let current = index(at: x) ?? frames.min(by: { abs($0.value.midX - x) < abs($1.value.midX - x) })?.key else { return }
                let step = direction == .rightToLeft ? -edge : edge
                let next = min(max(current + step, 0), providers.count - 1)
                proxy.scrollTo(next, anchor: edge < 0 ? .leading : .trailing)
                tick()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(Brand.ground)
    }

    private func row(scrubs: Bool) -> some View {
        let width = CGFloat(providers.count) * itemSize + CGFloat(max(providers.count - 1, 0)) * spacing
        return HStack(spacing: spacing) {
            ForEach(Array(providers.enumerated()), id: \.element.identityKey) { index, provider in
                ProviderBarItem(provider: provider, number: accountNumber(at: index),
                                isSelected: index == focusedIndex, size: itemSize)
                    .id(index)
                    .background(GeometryReader { geometry in
                        Color.clear.preference(key: ProviderFrames.self, value: [index: geometry.frame(in: .named("providerSlide"))])
                    })
                    .onTapGesture { select(index) }
                    .accessibilityAction { select(index) }
            }
        }
        .frame(width: width, height: itemSize)
        .background(alignment: .leading) { square }
        .contentShape(Rectangle())
        .highPriorityGesture(scrubs ? AnyGesture(scrub) : AnyGesture(heldScrub))
    }

    /// The amber rounded square behind the focused logo.
    @ViewBuilder
    private var square: some View {
        if let index = focusedIndex {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Brand.amber)
                .frame(width: itemSize, height: itemSize)
                .offset(x: CGFloat(index) * (itemSize + spacing) * (direction == .rightToLeft ? -1 : 1))
                .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8), value: index)
        }
    }

    private var scrub: some Gesture<Void> {
        DragGesture(minimumDistance: 8, coordinateSpace: .named("providerSlide"))
            .onChanged { update($0) }
            .onEnded { finish($0) }
            .map { _ in () }
    }

    private var heldScrub: some Gesture<Void> {
        LongPressGesture(minimumDuration: 0.35, maximumDistance: 8)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("providerSlide")))
            .onChanged { value in
                if case .second(true, let drag?) = value { update(drag) }
            }
            .onEnded { value in
                if case .second(true, let drag?) = value { finish(drag) }
                else { reset() }
            }
            .map { _ in () }
    }

    private func update(_ value: DragGesture.Value) {
        if BarSlide.cancelled(y: value.location.y, height: itemSize) { cancelled = true }
        guard !cancelled else { dragX = nil; return }
        if dragX == nil {
            guard BarSlide.activates(overflow: false, held: 0, dx: value.translation.width, dy: value.translation.height) else { return }
            feedback.prepare()
            _ = haptics.update(step: index(at: value.startLocation.x).map(Double.init), time: ProcessInfo.processInfo.systemUptime)
        }
        dragX = value.location.x
        tick()
    }

    private func tick() {
        guard let index = dragX.flatMap(index(at:)) else { return }
        if let tick = haptics.update(step: Double(index), time: ProcessInfo.processInfo.systemUptime) {
            feedback.perform(tick)
        }
    }

    private func finish(_ value: DragGesture.Value) {
        if dragX != nil, !cancelled, !BarSlide.cancelled(y: value.location.y, height: itemSize),
           let index = index(at: value.location.x) { select(index) }
        reset()
    }

    private func reset() {
        dragX = nil
        cancelled = false
        haptics = ChartHaptics()
    }

    private func index(at x: CGFloat) -> Int? {
        let ordered = frames.sorted { $0.key < $1.key }
        return BarSlide.item(at: x, frames: ordered.map { Double($0.value.minX)...Double($0.value.maxX) })
            .map { ordered[$0].key }
    }

    private func select(_ index: Int) {
        guard providers.indices.contains(index) else { return }
        onSelect(providers[index].identityKey)
    }

    private func accountNumber(at index: Int) -> Int? {
        providers.accountNumber(at: index)
    }
}

private struct ProviderFrames: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// One provider's logo in the bar: in its brand colour on the ground, or the dark ink on the amber square when
/// selected, with the account number and the attention dot. Drawn only; the bar's own item and
/// the iPhone Duo's side-bar button each add their own accessibility.
struct ProviderBarGlyph: View {
    let provider: ProviderUsage
    let number: Int?
    let isSelected: Bool
    let size: CGFloat
    /// Draws the amber square under the logo. The scrubbing bar draws one square that slides instead.
    var drawsSquare = false

    private var hasProblem: Bool { !provider.isOK && !provider.isNoPlan }

    var body: some View {
        ProviderLogo(providerID: provider.id, brandColored: !isSelected)
            // White on amber is forbidden, so the selected logo is the dark ink in both appearances.
            .foregroundStyle(isSelected ? Brand.onAmber : Brand.ink)
            .frame(width: size * 0.5, height: size * 0.5)
            .frame(width: size, height: size)
            .background {
                if drawsSquare, isSelected {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Brand.amber)
                }
            }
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
    }
}

extension ProviderUsage {
    /// "Claude, account 2, sample.user@example.com, needs attention".
    func barAccessibilityLabel(number: Int?) -> String {
        var parts = [name]
        if let number { parts.append("account \(number)") }
        if let account { parts.append(account) }
        if !isOK, !isNoPlan { parts.append("needs attention") }
        return parts.joined(separator: ", ")
    }
}

private struct ProviderBarItem: View {
    let provider: ProviderUsage
    let number: Int?
    let isSelected: Bool
    let size: CGFloat

    var body: some View {
        ProviderBarGlyph(provider: provider, number: number, isSelected: isSelected, size: size)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(provider.barAccessibilityLabel(number: number))
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
