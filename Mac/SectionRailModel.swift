import CoreGraphics
import Observation

/// A named section of a scrolling page, at `y` in the page's content.
struct RailSection: Equatable, Identifiable {
    let id: String
    let title: String
    let y: CGFloat
}

/// Where a page is scrolled to, as the section the rail marks.
@Observable
final class SectionRailModel {
    /// Space left above a section that is jumped to.
    static let margin: CGFloat = 8

    /// At least 2: the ticks are spread between the first section and the last.
    let minimumSections: Int
    private(set) var sections: [RailSection] = []
    private(set) var contentHeight: CGFloat = 0
    private(set) var viewportHeight: CGFloat = 0
    private(set) var current = 0

    @ObservationIgnored private var offset: CGFloat = 0
    /// The section last jumped to. It stays current where the page ends before the section can reach the top.
    @ObservationIgnored private var jump: (id: String, target: CGFloat, arrived: Bool)?

    var isShown: Bool { sections.count >= minimumSections && maxOffset > 1 }
    private var maxOffset: CGFloat { max(contentHeight - viewportHeight, 0) }

    init(minimumSections: Int) { self.minimumSections = max(minimumSections, 2) }

    func update(sections: [RailSection]) {
        self.sections = sections.sorted { $0.y < $1.y }
        refresh()
    }

    func update(offset: CGFloat, contentHeight: CGFloat, viewportHeight: CGFloat) {
        self.offset = offset
        if self.contentHeight != contentHeight { self.contentHeight = contentHeight }
        if self.viewportHeight != viewportHeight { self.viewportHeight = viewportHeight }
        if let jump {
            if abs(offset - jump.target) < 2 { self.jump?.arrived = true } else if jump.arrived { self.jump = nil }
        }
        refresh()
    }

    /// The person took over the scrolling, so a jump still under way no longer counts.
    func scrolledByHand() {
        jump = nil
        refresh()
    }

    /// Marks a section as current and returns the offset to scroll to.
    func jump(to index: Int) -> CGFloat? {
        guard sections.indices.contains(index) else { return nil }
        let target = target(index)
        jump = (sections[index].id, target, abs(offset - target) < 2)
        refresh()
        return target
    }

    /// The offset that shows a section. The first one shows the top of the page.
    func target(_ index: Int) -> CGFloat {
        index == 0 ? 0 : min(max(sections[index].y - Self.margin, 0), maxOffset)
    }

    /// The offset from which scrolling makes a section the current one. The page ends before the last
    /// ones can reach the top, so they take turns over the scrolling that is left, starting when the
    /// first of them comes into view.
    private func threshold(_ index: Int) -> CGFloat {
        guard let first = sections.indices.first(where: { $0 > 0 && sections[$0].y - Self.margin >= maxOffset }),
              index >= first else { return target(index) }
        let start = max(target(first - 1), sections[first].y - viewportHeight)
        return start + (maxOffset - start) * CGFloat(index - first + 1) / CGFloat(sections.count - first)
    }

    private func refresh() {
        var index = sections.indices.last { threshold($0) <= offset + 1 } ?? 0
        if let jump, let chosen = sections.firstIndex(where: { $0.id == jump.id }) { index = chosen }
        if current != index { current = index }
    }

    /// The tick nearest `y`, measured from the first tick.
    static func index(at y: CGFloat, spacing: CGFloat, count: Int) -> Int {
        guard count > 1, spacing > 0 else { return 0 }
        return Int(min(max((y / spacing).rounded(), 0), CGFloat(count - 1)))
    }
}
