import SwiftUI
#if os(iOS)
import UIKit
#endif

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
    @GestureState private var touching = false
    @State private var gestureStarted = false
    @State private var overflowTouching = false
    @State private var slideStart: CGPoint?
    @Environment(\.scenePhase) private var scenePhase
    private var isSliding: Bool { (touching || overflowTouching) && dragX != nil && !cancelled && scenePhase == .active }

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
            .task(id: isSliding) {
                guard isSliding else { return }
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(250)) }
                    catch { return }
                    guard isSliding, let x = dragX else { return }
                    let edge = BarSlide.edge(at: x, width: viewport)
                    guard edge != 0 else { continue }
                    guard let current = index(at: x) else { continue }
                    let next = BarSlide.nextItem(current: current, count: providers.count,
                                                 physicalEdge: edge, rightToLeft: direction == .rightToLeft)
                    // UnitPoint leading/trailing mirror in RTL; these edge coordinates do not.
                    // With no anchor SwiftUI moves only enough to reveal the adjacent item.
                    // This keeps it at the finger's physical edge in either layout direction.
                    proxy.scrollTo(next)
                }
            }
            .onChange(of: touching) { _, active in if !active { reset() } }
            .onChange(of: scenePhase) { _, phase in if phase != .active { reset() } }
            .onDisappear { reset() }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(Brand.ground)
    }

    @ViewBuilder
    private func row(scrubs: Bool) -> some View {
        let width = CGFloat(providers.count) * itemSize + CGFloat(max(providers.count - 1, 0)) * spacing
        let content = HStack(spacing: spacing) {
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
        if scrubs {
            content.highPriorityGesture(scrub)
        } else {
            #if os(iOS)
            content.background {
                ProviderHold(onMove: { start, point in
                    if !overflowTouching {
                        reset()
                        overflowTouching = true
                        gestureStarted = true
                    }
                    update(start: start, point: point)
                }, onEnd: { point in
                    if let point { finish(at: point) } else { reset() }
                })
            }
            #else
            content
            #endif
        }
    }

    /// The amber rounded square behind the focused logo.
    @ViewBuilder
    private var square: some View {
        if let index = focusedIndex {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Brand.amber)
                .frame(width: itemSize, height: itemSize)
                .padding(.leading, CGFloat(index) * (itemSize + spacing))
                .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8), value: index)
        }
    }

    private var scrub: some Gesture<Void> {
        DragGesture(minimumDistance: 8, coordinateSpace: .named("providerSlide"))
            .updating($touching) { _, active, _ in active = true }
            .onChanged { update($0) }
            .onEnded { finish($0) }
            .map { _ in () }
    }

    private func update(_ value: DragGesture.Value) {
        update(start: value.startLocation, point: value.location)
    }

    private func update(start: CGPoint, point: CGPoint) {
        if !gestureStarted {
            reset()
            gestureStarted = true
        }
        slideStart = start
        if BarSlide.cancelled(y: point.y, height: itemSize) { cancelled = true }
        guard !cancelled else { dragX = nil; return }
        if dragX == nil {
            guard BarSlide.activates(dx: point.x - start.x, dy: point.y - start.y) else { return }
            feedback.prepare()
            _ = haptics.update(step: index(at: start.x).map(Double.init), time: MonotonicTime.now)
        }
        dragX = point.x
        tick()
    }

    private func tick() {
        guard let index = dragX.flatMap(index(at:)) else { return }
        if let tick = haptics.update(step: Double(index), time: MonotonicTime.now) {
            feedback.perform(tick)
        }
    }

    private func finish(_ value: DragGesture.Value) { finish(at: value.location) }

    private func finish(at point: CGPoint) {
        // Both recognizers cancel the logo's own tap, so a slow or drifting tap that ends on the logo
        // it started on selects here.
        let target = index(at: point.x)
        let tapped = target == slideStart.flatMap { index(at: $0.x) }
        if dragX != nil || tapped, !cancelled, !BarSlide.cancelled(y: point.y, height: itemSize),
           let target { select(target) }
        reset()
    }

    private func reset() {
        dragX = nil
        gestureStarted = false
        overflowTouching = false
        slideStart = nil
        cancelled = false
        haptics = ChartHaptics()
    }

    private func index(at x: CGFloat) -> Int? {
        let ordered = frames.sorted { $0.key < $1.key }
        return BarSlide.item(at: x, width: viewport, frames: ordered.map { Double($0.value.minX)...Double($0.value.maxX) })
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

#if os(iOS)
/// Attach to the real horizontal scroll view, so its pan recognizer wins quick swipes.
/// A successful hold cancels pending taps and temporarily stops native scrolling.
private struct ProviderHold: UIViewRepresentable {
    let onMove: (CGPoint, CGPoint) -> Void
    let onEnd: (CGPoint?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onMove: onMove, onEnd: onEnd) }
    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        probe.attach = { [weak coordinator = context.coordinator] view in coordinator?.attach(from: view) }
        return probe
    }
    func updateUIView(_ view: Probe, context: Context) {
        context.coordinator.onMove = onMove
        context.coordinator.onEnd = onEnd
        context.coordinator.attach(from: view)
    }
    static func dismantleUIView(_ view: Probe, coordinator: Coordinator) {
        let interrupted = coordinator.isHolding
        coordinator.detach()
        // SwiftUI state can't change while the view is being removed.
        if interrupted { DispatchQueue.main.async { coordinator.onEnd(nil) } }
    }

    final class Probe: UIView {
        var attach: ((UIView) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { attach?(self) }
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onMove: (CGPoint, CGPoint) -> Void
        var onEnd: (CGPoint?) -> Void
        private weak var scroll: UIScrollView?
        private var start: CGPoint?
        var isHolding: Bool { start != nil }
        private var previousScrollEnabled: Bool?
        private var cancellationObserver: NSObjectProtocol?
        private lazy var hold: UILongPressGestureRecognizer = {
            let recognizer = UILongPressGestureRecognizer(target: self, action: #selector(changed))
            recognizer.minimumPressDuration = 0.35
            recognizer.allowableMovement = 8
            recognizer.delegate = self
            return recognizer
        }()
        init(onMove: @escaping (CGPoint, CGPoint) -> Void, onEnd: @escaping (CGPoint?) -> Void) {
            self.onMove = onMove
            self.onEnd = onEnd
            super.init()
            cancellationObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.willResignActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                guard let self else { return }
                self.hold.isEnabled = false
                self.restoreScrolling()
                self.onEnd(nil)
                self.hold.isEnabled = true
            }
        }
        deinit {
            if let cancellationObserver { NotificationCenter.default.removeObserver(cancellationObserver) }
        }
        func attach(from view: UIView) {
            var ancestor = view.superview
            while let current = ancestor {
                if let candidate = current as? UIScrollView {
                    guard candidate !== scroll else { return }
                    detach()
                    scroll = candidate
                    candidate.addGestureRecognizer(hold)
                    return
                }
                ancestor = current.superview
            }
        }
        func detach() {
            restoreScrolling()
            scroll?.removeGestureRecognizer(hold)
            scroll = nil
        }
        private func restoreScrolling() {
            if let enabled = previousScrollEnabled { scroll?.isScrollEnabled = enabled }
            previousScrollEnabled = nil
            start = nil
        }
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            !UIAccessibility.isVoiceOverRunning
        }
        @objc private func changed(_ gesture: UILongPressGestureRecognizer) {
            guard let scroll else { return }
            let location = gesture.location(in: scroll)
            let point = CGPoint(x: location.x - scroll.bounds.minX, y: location.y - scroll.bounds.minY)
            switch gesture.state {
            case .began:
                start = point
                previousScrollEnabled = scroll.isScrollEnabled
                scroll.isScrollEnabled = false
                onMove(point, point)
            case .changed:
                if let start { onMove(start, point) }
            case .ended:
                onEnd(point)
                restoreScrolling()
            case .cancelled, .failed:
                onEnd(nil)
                restoreScrolling()
            default: break
            }
        }
    }
}
#endif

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
