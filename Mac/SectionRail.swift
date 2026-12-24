import SwiftUI

/// A page's scroll view, with a rail of ticks in its left margin: one per `railSection`. Hidden while
/// the page fits its window or has fewer than `minimumSections`.
struct RailScrollView<Content: View>: View {
    private let content: Content
    @State private var model: SectionRailModel
    @State private var position = ScrollPosition(edge: .top)
    @State private var page = PageScroller()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(minimumSections: Int = 3, @ViewBuilder content: () -> Content) {
        self.content = content()
        _model = State(initialValue: SectionRailModel(minimumSections: minimumSections))
    }

    private struct Extent: Equatable { let offset, content, viewport: CGFloat }

    var body: some View {
        ScrollView {
            content.coordinateSpace(.named(RailSectionKey.space))
                .background(PageScrollerView(page: page))
        }
        // Tab goes through the page, then to its rail, instead of meeting the rail halfway down.
        .focusSection()
        .scrollPosition($position)
        .onScrollGeometryChange(for: Extent.self) {
            Extent(offset: $0.contentOffset.y + $0.contentInsets.top, content: $0.contentSize.height,
                   viewport: $0.containerSize.height)
        } action: { _, extent in
            model.update(offset: extent.offset, contentHeight: extent.content, viewportHeight: extent.viewport)
        }
        .onScrollPhaseChange { _, phase in
            if phase == .interacting { model.scrolledByHand() }
        }
        .onPreferenceChange(RailSectionKey.self) { sections in
            MainActor.assumeIsolated { model.update(sections: sections) }
        }
        .overlay(alignment: .leading) {
            SectionRail(model: model, scroll: { page.view?.enclosingScrollView?.scrollWheel(with: $0) }) { index in
                guard let offset = model.jump(to: index) else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { position.scrollTo(y: offset) }
            }
            .focusSection()
        }
    }
}

/// A view in the page's scroll view, to find that from the rail beside it.
@MainActor
private final class PageScroller { weak var view: NSView? }

private struct PageScrollerView: NSViewRepresentable {
    let page: PageScroller

    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ view: NSView, context: Context) { page.view = view }

    private final class Probe: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

struct RailSectionKey: PreferenceKey {
    static let space = "railContent"
    static let defaultValue: [RailSection] = []
    static func reduce(value: inout [RailSection], nextValue: () -> [RailSection]) { value += nextValue() }
}

extension View {
    /// Gives this section of a `RailScrollView` a tick. `id` defaults to the title.
    func railSection(_ title: String, id: String? = nil) -> some View {
        background {
            GeometryReader { geometry in
                Color.clear.preference(key: RailSectionKey.self, value: [
                    RailSection(id: id ?? title, title: title,
                                y: geometry.frame(in: .named(RailSectionKey.space)).minY),
                ])
            }
        }
    }
}

/// The ticks. The one under the pointer, or else the current section's, is longest and brightest and
/// its neighbours taper off. A click or a drag jumps, and pointing names the section.
private struct SectionRail: View {
    let model: SectionRailModel
    let scroll: (NSEvent) -> Void
    let jump: (Int) -> Void

    /// The page's left margin is 32, and the highlight on the rows in Machines reaches 8 into it.
    private static let width: CGFloat = 24
    private static let spacing: CGFloat = 10
    private static let reach: CGFloat = 10

    @State private var pointed: Int?
    @State private var dragged: Int?
    @GestureState private var isDragging = false
    @State private var focused = false
    @ObservedObject private var keyboard = KeyboardUse.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if model.isShown {
            let sections = model.sections
            let spacing = min(Self.spacing, max(model.viewportHeight - 64, 0) / CGFloat(sections.count - 1))
            let centre = min(dragged ?? pointed ?? model.current, sections.count - 1)
            let named = dragged ?? pointed ?? (focused && keyboard.isCurrent ? model.current : nil)
            WindowStaysPut(onScroll: scroll)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point): pointed = index(at: point, spacing)
                    case .ended: pointed = nil
                    }
                }
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($isDragging) { _, state, _ in state = true }
                    .onChanged { value in
                        let index = index(at: value.location, spacing)
                        guard index != dragged else { return }
                        dragged = index
                        jump(index)
                    }
                    .onEnded { value in
                        // The pointer may have left the rail during the drag.
                        if !CGRect(origin: .zero, size: size(spacing)).contains(value.location) { pointed = nil }
                    })
                // Also after a cancelled drag, which never calls onEnded.
                .onChange(of: isDragging) { _, active in if !active { dragged = nil } }
                // The rail can go while it is in use, when a section does, and nothing else says so.
                .onDisappear { (pointed, dragged, focused) = (nil, nil, false) }
                .frame(width: Self.width, height: size(spacing).height)
                .overlay(alignment: .topLeading) { ticks(sections, centre: centre, spacing) }
                .overlay(alignment: .topLeading) {
                    if let named, sections.indices.contains(named) {
                        label(sections[named].title)
                            .offset(x: Self.width + 6, y: Self.reach + CGFloat(named) * spacing - 14)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: centre)
                .keyboardStop(ring: 6, onFocus: { focused = $0 })
                .onKeyPress(keys: [.upArrow, .downArrow, .home, .end], phases: [.down, .repeat]) { press in
                    switch press.key {
                    case .upArrow: step(-1)
                    case .downArrow: step(1)
                    case .home: jump(0)
                    default: jump(sections.count - 1)
                    }
                    return .handled
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Sections on this page")
                .accessibilityValue(sections[min(model.current, sections.count - 1)].title)
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: step(1)
                    case .decrement: step(-1)
                    @unknown default: break
                    }
                }
        }
    }

    private func ticks(_ sections: [RailSection], centre: Int, _ spacing: CGFloat) -> some View {
        ForEach(Array(sections.enumerated()), id: \.element.id) { index, _ in
            let distance = abs(index - centre)
            Capsule()
                .fill(Brand.ink)
                .frame(width: 18, height: 2)
                .scaleEffect(x: [1, 0.7, 0.5][safe: distance] ?? 0.35, anchor: .leading)
                .opacity(index == model.current ? max(opacity(distance), 0.7) : opacity(distance))
                .offset(x: 4, y: Self.reach + CGFloat(index) * spacing - 1)
        }
        .allowsHitTesting(false)
    }

    private func opacity(_ distance: Int) -> Double { [0.9, 0.55, 0.4][safe: distance] ?? 0.28 }

    private func label(_ title: String) -> some View {
        Text(title)
            .brandFont(.label)
            .foregroundStyle(Brand.ink)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Brand.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
            .allowsHitTesting(false)
    }

    private func step(_ by: Int) {
        jump(min(max(model.current + by, 0), model.sections.count - 1))
    }

    private func index(at point: CGPoint, _ spacing: CGFloat) -> Int {
        SectionRailModel.index(at: point.y - Self.reach, spacing: spacing, count: model.sections.count)
    }

    private func size(_ spacing: CGFloat) -> CGSize {
        CGSize(width: Self.width, height: CGFloat(model.sections.count - 1) * spacing + Self.reach * 2)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
