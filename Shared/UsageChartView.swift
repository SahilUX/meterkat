import Accessibility
import Charts
import SwiftUI

/// The usage graph (`docs/design-system.md`, "The usage graph"): a solid ink
/// line for use so far over an amber area, a dashed ink forecast, a dotted
/// even-pace line and an amber "now" point, on a 0–100% scale that grows past
/// the limit when usage does. In remaining mode the plot runs from 100% down.
/// The maths comes from `UsageProjection`; this view only draws it.
struct UsageChartView: View {
    let window: UsageWindow
    let providerID: String
    var mode: BarMode = .used
    /// This window's recorded samples from `UsageHistory`, oldest first.
    let samples: [UsageSample]
    var now: Date = .now
    var predictionData: UsagePredictionData? = nil
    /// The plot alone at `compactChartHeight`, for rows in a list. Otherwise
    /// a taller plot with the forecast, legend and basis under it.
    var isCompact = false
    var compactChartHeight: CGFloat = 120
    /// Adds the window name and value above the plot, and the reset line under it.
    var showsHeader = false
    /// The provider named in the spoken summary; the known name for `providerID` by default.
    var providerName: String? = nil
    /// When these numbers were fetched, for the spoken summary.
    var updatedAt: Date? = nil
    /// The numbers are a saved copy, not a live reading.
    var isCached = false
    /// Appended to the reset line when the data is stale or cached, e.g. "Cached · 12 min ago".
    var freshness: String? = nil
    /// Hover or drag over the plot to read a past value. Off where a click on
    /// the graph opens its detail instead.
    var inspectable = true
    #if os(macOS)
    /// Told when a sideways drag over the plot starts and ends. Setting it lets the pointer read the
    /// graph where `inspectable` is off; the owner then ignores the click that ends the drag.
    var onScrub: ((Bool) -> Void)? = nil
    /// The last key pressed in the control this graph is inside, where that is the Tab stop. Nil when it loses focus.
    var forwardedKey: ForwardedKey? = nil

    struct ForwardedKey: Equatable {
        let id = UUID()
        let press: KeyPress
        static func == (old: Self, new: Self) -> Bool { old.id == new.id }
    }
    /// Where the pointer rested when an arrow key last read the graph. It takes over once it moves.
    @State private var keyedPointer: CGPoint?
    static let readingKeys: Set<KeyEquivalent> = [.leftArrow, .rightArrow, .home, .end]
    #endif
    /// The one-line outlook under the plot ("Runs out in ~2 hr"). Off where
    /// the surrounding view says it in fuller words.
    var showsOutlook = true

    @State private var selectedElapsed: Double?
    @State private var haptics = ChartHaptics()
    @State private var scrubbing = false
    @State private var feedback = ChartFeedback()
    @Environment(\.brandContext) private var context
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let state = self.state
        VStack(alignment: .leading, spacing: isCompact ? 6 : 10) {
            if showsHeader { header }
            switch state {
            case .reset:
                placeholder(UsageGraphText.resetPassed)
            case .noHistory:
                placeholder(UsageGraphText.noHistory)
            case .noGraph:
                // No cycle to plot against and too few readings to draw:
                // the number and reset line carry it, with no placeholder.
                EmptyView()
            case .ready(let plot):
                chart(plot)
                    .frame(height: plotHeight)
            }
            if showsHeader, let line = footerLine {
                Text(line)
                    .brandFont(.meta)
                    .foregroundStyle(Brand.inkSecondary)
            }
            if case .ready(let plot) = state {
                if showsOutlook { outlookLabel(plot.projection) }
                if !isCompact {
                    UsageGraphLegend()
                    Text(plot.projection?.basisDescription ?? "Not enough data for a forecast")
                        .brandFont(.meta)
                        .foregroundStyle(Brand.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        #if os(macOS)
        .modifier(ReadingKeys(isStop: inspectable && state.plot != nil,
                              onBlur: stopReading,
                              onPress: { press in state.plot.map { read(press, $0) } ?? .ignored }))
        .onChange(of: forwardedKey) { _, key in
            if let key, let plot = state.plot { _ = read(key.press, plot) } else { stopReading() }
        }
        #endif
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenSummary)
        .accessibilityValue(state.plot.flatMap { plot in
            selectedElapsed.map { inspectionText(at: $0, plot) }
        } ?? "")
        .modifier(ChartDescriptorModifier(descriptor: descriptor(for: state)))
    }

    private var plotHeight: CGFloat { isCompact ? compactChartHeight : 220 }

    // MARK: State

    private enum State {
        case reset
        case noHistory
        /// A window with no known start or length (e.g. a credit or key
        /// limit) and fewer than two readings.
        case noGraph
        case ready(Plot)

        var plot: Plot? { if case .ready(let plot) = self { plot } else { nil } }
    }

    private struct Point: Identifiable {
        var elapsed: Double
        /// Used or remaining, per `mode`. May pass 100 (or drop below 0) when
        /// the provider reports usage over the limit.
        var value: Double
        var id: Double { elapsed }
    }

    private struct Plot {
        var start: Date
        var length: Double
        var nowX: Double
        var nowValue: Double
        var actual: [Point]
        var projected: [Point]
        var evenPace: [Point]
        var yDomain: ClosedRange<Double>
        var projection: UsageProjection?
        /// Without one the graph runs from the first reading to now, so `length` grows.
        var hasCycle: Bool
    }

    /// Used so far, unclamped above so over-limit readings draw honestly.
    private var currentUsed: Double {
        window.isReset(at: now) ? 0 : max(window.percent, 0)
    }

    /// A used percentage as plotted in the chosen mode.
    private func plotted(used: Double) -> Double {
        mode.value(used: max(used, 0))
    }

    private var state: State {
        if window.isReset(at: now) { return .reset }
        guard let start = window.windowStart, let seconds = window.windowSeconds, seconds > 0 else {
            return recordedOnly
        }
        let length = Double(seconds)
        let cycle = samples
            .filter { $0.date >= start && $0.date <= now }
            .sorted { $0.date < $1.date }
        let nowX = min(max(now.timeIntervalSince(start), 0), length)
        let nowValue = plotted(used: currentUsed)
        var actual = cycle.map { Point(elapsed: $0.date.timeIntervalSince(start), value: plotted(used: $0.percent)) }
        if let last = actual.last, last.elapsed < nowX {
            actual.append(Point(elapsed: nowX, value: nowValue))
        }
        // A single reading is a dot, not a history; never invent a line from zero.
        guard actual.count >= 2 else { return .noHistory }

        let projection = UsageProjection.resolve(window: window, samples: cycle, data: predictionData, now: now)
        let projected = projection.map { projectedPoints($0, start: start, length: length, nowX: nowX, nowValue: nowValue) } ?? []
        let evenPace = [Point(elapsed: 0, value: plotted(used: 0)), Point(elapsed: length, value: plotted(used: 100))]

        let values = (actual + projected).map(\.value) + [0, 100]
        // Past the limit the scale grows to the highest value, in steps of 5.
        let upper = max(100, ((values.max() ?? 100) / 5).rounded(.up) * 5)
        let lower = min(0, ((values.min() ?? 0) / 5).rounded(.down) * 5)
        return .ready(Plot(start: start, length: length, nowX: nowX, nowValue: nowValue, actual: actual,
                           projected: projected, evenPace: evenPace, yDomain: lower...upper, projection: projection,
                           hasCycle: true))
    }

    /// For a window with no cycle (no reset time or length): the recorded
    /// readings from the first one to now, with no even pace or forecast.
    private var recordedOnly: State {
        let readings = samples.filter { $0.date <= now }.sorted { $0.date < $1.date }
        guard let first = readings.first else { return .noGraph }
        let length = max(now.timeIntervalSince(first.date), 1)
        let nowValue = plotted(used: currentUsed)
        var actual = readings.map { Point(elapsed: $0.date.timeIntervalSince(first.date), value: plotted(used: $0.percent)) }
        if let last = actual.last, last.elapsed < length {
            actual.append(Point(elapsed: length, value: nowValue))
        }
        guard actual.count >= 2 else { return .noGraph }
        let values = actual.map(\.value) + [0, 100]
        let upper = max(100, ((values.max() ?? 100) / 5).rounded(.up) * 5)
        let lower = min(0, ((values.min() ?? 0) / 5).rounded(.down) * 5)
        return .ready(Plot(start: first.date, length: length, nowX: length, nowValue: nowValue, actual: actual,
                           projected: [], evenPace: [], yDomain: lower...upper, projection: nil,
                           hasCycle: false))
    }

    /// From now to the reset. When the limit is hit first, the forecast runs
    /// to the limit and stays there until the reset.
    private func projectedPoints(_ projection: UsageProjection, start: Date, length: Double,
                                 nowX: Double, nowValue: Double) -> [Point] {
        let from = Point(elapsed: nowX, value: nowValue)
        if projection.current >= 100 {
            return [from, Point(elapsed: length, value: nowValue)]
        }
        if let runsOutAt = projection.runsOutAt {
            let x = min(max(runsOutAt.timeIntervalSince(start), nowX), length)
            let limit = plotted(used: 100)
            // Points are keyed by time, so never add a second one at now.
            return x > nowX && x < length
                ? [from, Point(elapsed: x, value: limit), Point(elapsed: length, value: limit)]
                : [from, Point(elapsed: length, value: limit)]
        }
        return [from, Point(elapsed: length, value: plotted(used: projection.projectedAtReset))]
    }

    /// Ticks while a horizontal scrub drag is active: not on a tap, a vertical page scroll or the arrow keys.
    private func tickIfScrubbing(_ plot: Plot) {
        guard scrubbing else { return }
        let step = selectedElapsed.flatMap { hapticStep(at: $0, plot) }
        #if os(macOS)
        let landmarks = notableSteps(plot)
        #else
        let landmarks: [Double] = []
        #endif
        if let tick = haptics.update(step: step, notable: step.map { notableSteps(plot).contains($0) } ?? false,
                                     landmarks: landmarks, time: MonotonicTime.now) {
            feedback.perform(tick)
        }
    }

    private func notableSteps(_ plot: Plot) -> [Double] {
        let limit = ChartInspection.limit(nowX: plot.nowX, length: plot.length, hasForecast: !plot.projected.isEmpty)
        return [plot.nowX] + (plot.evenPace.isEmpty || limit < plot.length ? [] : [plot.length])
            + plot.projected.dropFirst().dropLast().map(\.elapsed)
    }

    private func hapticStep(at elapsed: Double, _ plot: Plot) -> Double? {
        let limit = ChartInspection.limit(nowX: plot.nowX, length: plot.length, hasForecast: !plot.projected.isEmpty)
        return ChartHaptics.step(at: elapsed, range: 0...limit,
                                 samples: plot.actual.map(\.elapsed), notable: notableSteps(plot))
    }

    #if os(macOS)
    /// The pointer read `elapsed` with no button down, having moved there from `from`. Leaving the plot by
    /// a side ticks only for a landmark on the way out.
    private func hovered(from: Double?, to elapsed: Double?, leaving: Bool, _ plot: Plot) {
        let step = elapsed.flatMap { hapticStep(at: $0, plot) }
        let notable = notableSteps(plot)
        if let tick = haptics.hover(from: from.flatMap { hapticStep(at: $0, plot) }, to: step,
                                    notable: step.map { notable.contains($0) } ?? false,
                                    landmarks: notable, time: MonotonicTime.now), !leaving || tick == .notable {
            feedback.perform(tick)
        }
    }

    /// Added only where the graph is itself the Tab stop, so it isn't a second one inside a button.
    private struct ReadingKeys: ViewModifier {
        let isStop: Bool
        let onBlur: () -> Void
        let onPress: (KeyPress) -> KeyPress.Result

        func body(content: Content) -> some View {
            if isStop {
                content
                    .keyboardStop(onFocus: { if !$0 { onBlur() } })
                    .onKeyPress(keys: readingKeys, phases: [.down, .repeat], action: onPress)
            } else {
                content
            }
        }
    }

    /// The arrow keys read the graph from Now, in steps of 1% of it, or 10% with Shift. Escape stops, and a second one does what it always does.
    private func read(_ press: KeyPress, _ plot: Plot) -> KeyPress.Result {
        let limit = ChartInspection.limit(nowX: plot.nowX, length: plot.length, hasForecast: !plot.projected.isEmpty)
        let step = limit / 100 * (press.modifiers.contains(.shift) ? 10 : 1)
        let from = selectedElapsed ?? plot.nowX
        switch press.key {
        case .leftArrow: selectedElapsed = max(from - step, 0)
        case .rightArrow: selectedElapsed = min(from + step, limit)
        case .home: selectedElapsed = 0
        case .end: selectedElapsed = limit
        default: return .ignored
        }
        keyedPointer = NSEvent.mouseLocation
        KeyboardUse.shared.escape = (NSApp.keyWindow, { selectedElapsed = nil })
        return .handled
    }

    private func stopReading() {
        selectedElapsed = nil
        KeyboardUse.shared.escape = nil
    }
    #endif

    // MARK: Chart

    private func chart(_ plot: Plot) -> some View {
        let limit = ChartInspection.limit(nowX: plot.nowX, length: plot.length, hasForecast: !plot.projected.isEmpty)
        let inspectedX = selectedElapsed.map { min(max($0, 0), limit) }
        let inspectedValue = inspectedX.map { value(at: $0, points: plot.actual + plot.projected.filter { $0.elapsed > plot.nowX }, fallback: plot.nowValue) }
        let baseline = plot.yDomain.lowerBound
        let nowX = plot.nowX
        let axisLabelGap = axisLabelGap
        let edges = UsageGraphText.axisEdges(nowFraction: nowX / plot.length,
                                             onlyNow: dynamicTypeSize.isAccessibilitySize)
        let nowEndsAtPoint = UsageGraphText.nowLabelEndsAtPoint(nowFraction: nowX / plot.length)
        let startLabel = UsageGraphText.axisLabel(plot.start, windowSeconds: plot.length)
        let endLabel = UsageGraphText.axisLabel(plot.start.addingTimeInterval(plot.length), windowSeconds: plot.length)
        let limitLabel = limitLabel(plot.yDomain)
        let limitValue = plotted(used: 100)

        return Chart {
            ForEach(plot.actual) { point in
                AreaMark(
                    x: .value("Time", point.elapsed),
                    yStart: .value("Base", baseline),
                    yEnd: .value(mode.label, point.value),
                    series: .value("Line", "Area")
                )
                .foregroundStyle(Brand.amberArea)
                .interpolationMethod(.linear)
            }

            ForEach(plot.evenPace) { point in
                LineMark(
                    x: .value("Time", point.elapsed),
                    y: .value(mode.label, point.value),
                    series: .value("Line", "Even pace")
                )
                .foregroundStyle(Brand.inkSecondary)
                .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [0.5, 4]))
            }

            ForEach(plot.projected) { point in
                LineMark(
                    x: .value("Time", point.elapsed),
                    y: .value(mode.label, point.value),
                    series: .value("Line", "Forecast")
                )
                .foregroundStyle(Brand.ink)
                .lineStyle(StrokeStyle(lineWidth: 1.5, lineJoin: .round, dash: [5, 4]))
            }

            ForEach(plot.actual) { point in
                LineMark(
                    x: .value("Time", point.elapsed),
                    y: .value(mode.label, point.value),
                    series: .value("Line", "So far")
                )
                .foregroundStyle(Brand.ink)
                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                .interpolationMethod(.linear)
            }

            if let inspectedX, let inspectedValue {
                RuleMark(x: .value("Selected time", inspectedX))
                    .foregroundStyle(Brand.inkSecondary)
                    .lineStyle(StrokeStyle(lineWidth: 1))
                PointMark(x: .value("Selected time", inspectedX), y: .value(mode.label, inspectedValue))
                    .symbol { Circle().fill(Brand.ink).frame(width: 7, height: 7) }
            }

            PointMark(x: .value("Time", plot.nowX), y: .value(mode.label, plot.nowValue))
                .symbol { NowPoint() }
        }
        .chartXScale(domain: 0...plot.length)
        .chartYScale(domain: plot.yDomain)
        // Only values that never move: Swift Charts keeps the label of every axis value it is ever
        // given for as long as the chart lives, so "Now" would add one a minute, as would the end
        // of a graph with no cycle. A hidden label also keeps the line's height for "Now".
        .chartXAxis {
            AxisMarks(values: plot.hasCycle ? [0, plot.length] : [0]) { value in
                let isStart = value.index == 0
                AxisValueLabel(anchor: isStart ? .topLeading : .topTrailing, collisionResolution: .disabled) {
                    Text(isStart ? startLabel : endLabel)
                        .opacity((isStart ? edges.start : edges.end) ? 1 : 0)
                }
                .font(.brand(.meta, context))
                .foregroundStyle(Brand.inkSecondary)
            }
        }
        .chartBackground { proxy in
            GeometryReader { geometry in
                if let anchor = proxy.plotFrame, let x = proxy.position(forX: nowX) {
                    let frame = geometry[anchor]
                    Text("Now")
                        .font(.brand(.meta, context))
                        .foregroundStyle(Brand.inkSecondary)
                        .fixedSize()
                        // As Swift Charts does with its own labels: it may run past the plot's right edge,
                        // and is hidden once its middle would.
                        .visualEffect { label, proxy in
                            label.opacity(nowEndsAtPoint || x + axisLabelGap + proxy.size.width / 2 <= frame.width ? 1 : 0)
                        }
                        .alignmentGuide(.leading) { (nowEndsAtPoint ? $0.width + axisLabelGap : -axisLabelGap) - frame.minX - x }
                        .alignmentGuide(.top) { _ in -frame.maxY - axisLabelGap }
                        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, 100]) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1))
                    .foregroundStyle(Brand.inkFaint)
                AxisValueLabel(collisionResolution: .disabled) {
                    // One width for "100%", "0%" and "Limit", so stacked graphs share a left edge.
                    let percent = value.as(Double.self) ?? 0
                    Text(abs(percent - limitValue) < 0.5 ? limitLabel : UsageFormat.percent(percent))
                        .frame(minWidth: BrandRole.meta.size(in: context) * 2.6, alignment: .trailing)
                }
                .font(.brand(.meta, context))
                .foregroundStyle(Brand.inkSecondary)
            }
        }
        .chartLegend(.hidden)
        .modifier(inspection(plot))
        .onChange(of: selectedElapsed) { _, elapsed in
            tickIfScrubbing(plot)
            #if os(macOS)
            if elapsed == nil { KeyboardUse.shared.escape = nil }
            #endif
        }
        #if os(macOS)
        .onDisappear { if selectedElapsed != nil { stopReading() } }
        #endif
        .onChange(of: scrubbing) { _, active in
            if active {
                feedback.prepare()
                tickIfScrubbing(plot)
            } else {
                _ = haptics.update(step: nil, time: MonotonicTime.now)
            }
        }
        .overlay(alignment: inspectionAlignment(value: inspectedValue, plot)) {
            if let inspectedX {
                inspectionLabel(inspectionText(at: inspectedX, plot))
            }
        }
    }

    private func inspection(_ plot: Plot) -> InspectionModifier {
        #if os(macOS)
        InspectionModifier(isOn: inspectable || onScrub != nil, selection: $selectedElapsed, scrubbing: $scrubbing,
                           keyedPointer: keyedPointer,
                           onHover: { hovered(from: $0, to: $1, leaving: $2, plot) }, onScrub: onScrub)
        #else
        InspectionModifier(isOn: inspectable, selection: $selectedElapsed, scrubbing: $scrubbing)
        #endif
    }

    private func inspectionAlignment(value: Double?, _ plot: Plot) -> Alignment {
        let midpoint = (plot.yDomain.lowerBound + plot.yDomain.upperBound) / 2
        return value.map { $0 > midpoint } == true ? .bottomLeading : .topLeading
    }

    private func inspectionText(at elapsed: Double, _ plot: Plot) -> String {
        let limit = ChartInspection.limit(nowX: plot.nowX, length: plot.length, hasForecast: !plot.projected.isEmpty)
        let x = min(max(elapsed, 0), limit)
        let time = plot.start.addingTimeInterval(x).formatted(date: .abbreviated, time: .shortened)
        let value = value(at: x, points: plot.actual + plot.projected.filter { $0.elapsed > plot.nowX }, fallback: plot.nowValue)
        let usage = "\(UsageFormat.percent(max(value, 0))) \(mode == .used ? "used" : "left")"
        let share = plot.hasCycle ? UsageGraphText.timeShare(elapsed: x, length: plot.length, mode: mode) : nil
        let forecast = x > plot.nowX ? "Forecast" : nil
        return [time, forecast, usage, share].compactMap { $0 }.joined(separator: " · ")
    }

    private func inspectionLabel(_ reading: String) -> some View {
        Text(reading)
            .fixedSize(horizontal: false, vertical: true)
            .brandFont(.meta)
            .foregroundStyle(Brand.ink)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Brand.ground, in: RoundedRectangle(cornerRadius: 10))
            .padding(.leading, 36)
            .allowsHitTesting(false)
    }

    private func value(at elapsed: Double, points: [Point], fallback: Double) -> Double {
        guard let first = points.first, let last = points.last else { return fallback }
        guard elapsed > first.elapsed else { return first.value }
        guard elapsed < last.elapsed else { return last.value }
        for pair in zip(points, points.dropFirst()) where elapsed <= pair.1.elapsed {
            let span = pair.1.elapsed - pair.0.elapsed
            guard span > 0 else { return pair.1.value }
            let fraction = (elapsed - pair.0.elapsed) / span
            return pair.0.value + (pair.1.value - pair.0.value) * fraction
        }
        return last.value
    }

    // MARK: Axes

    /// The space Swift Charts leaves between an axis label and its point, both ways.
    private var axisLabelGap: CGFloat { 4 }

    /// "Limit" once the scale grows past the limit, its percentage until then.
    private func limitLabel(_ yDomain: ClosedRange<Double>) -> String {
        let pastLimit = mode == .used ? yDomain.upperBound > 100 : yDomain.lowerBound < 0
        return pastLimit ? "Limit" : UsageFormat.percent(plotted(used: 100))
    }

    // MARK: Header and text

    private var title: String { window.displayTitle(providerID: providerID) }

    private var header: some View {
        // At accessibility sizes the name and the value stack, so neither is squeezed.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return layout {
            Text(title)
                .brandFont(.section)
                .foregroundStyle(Brand.ink)
                .fixedSize(horizontal: false, vertical: true)
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(UsageFormat.percent(max(plotted(used: currentUsed), 0)))
                    .brandFont(.number)
                    .foregroundStyle(Brand.ink)
                    .contentTransition(.numericText())
                Text(mode == .used ? "used" : "left")
                    .brandFont(.meta)
                    .foregroundStyle(Brand.inkSecondary)
            }
            .fixedSize()
        }
    }

    private var footerLine: String? {
        let parts = [UsageGraphText.resetLine(resetsAt: window.resetsAt, now: now), freshness].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "Runs out in ~2 hr 10 min" in ink with a warning symbol, or the calm
    /// outlook in secondary ink. Colour never carries the warning alone.
    @ViewBuilder
    private func outlookLabel(_ projection: UsageProjection?) -> some View {
        if let projection {
            let warns = projection.runsOutBeforeReset || projection.current >= 100
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if warns {
                    Image(systemName: "exclamationmark.triangle")
                        .imageScale(.small)
                        .accessibilityHidden(true)
                }
                Text(projection.outlookText)
            }
            .brandFont(.meta)
            .foregroundStyle(warns ? Brand.ink : Brand.inkSecondary)
        } else {
            Text("Forecast unavailable")
                .brandFont(.meta)
                .foregroundStyle(Brand.inkSecondary)
        }
    }

    private func placeholder(_ message: String) -> some View {
        Text(message)
            .brandFont(.meta)
            .foregroundStyle(Brand.inkSecondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: plotHeight, maxHeight: plotHeight, alignment: .leading)
    }

    // MARK: Accessibility

    private var spokenSummary: String {
        UsageGraphText.spokenSummary(
            provider: providerName ?? ProviderID(rawValue: providerID)?.displayName,
            window: title,
            usedPercent: currentUsed,
            mode: mode,
            resetsAt: window.resetsAt,
            updatedAt: updatedAt,
            isCached: isCached,
            now: now
        )
    }

    private func descriptor(for state: State) -> UsageChartDescriptor? {
        guard case .ready(let plot) = state else { return nil }
        return UsageChartDescriptor(
            title: title,
            summary: spokenSummary,
            start: plot.start,
            length: plot.length,
            yDomain: plot.yDomain,
            mode: mode,
            series: [
                ("So far", plot.actual.map { ($0.elapsed, $0.value) }),
                ("Forecast", plot.projected.map { ($0.elapsed, $0.value) }),
                ("Even pace", plot.evenPace.map { ($0.elapsed, $0.value) }),
            ]
        )
    }
}

/// The amber "now" point: radius 4.5 with a 2 pt ink ring.
private struct NowPoint: View {
    var body: some View {
        ZStack {
            Circle().fill(Brand.ink).frame(width: 13, height: 13)
            Circle().fill(Brand.amber).frame(width: 9, height: 9)
        }
    }
}

/// The graph's data for VoiceOver's audio graph and chart rotor.
private struct UsageChartDescriptor: AXChartDescriptorRepresentable {
    var title: String
    var summary: String
    var start: Date
    var length: Double
    var yDomain: ClosedRange<Double>
    var mode: BarMode
    var series: [(name: String, points: [(x: Double, y: Double)])]

    func makeChartDescriptor() -> AXChartDescriptor {
        let start = self.start
        let xAxis = AXNumericDataAxisDescriptor(title: "Time", range: 0...length, gridlinePositions: []) { elapsed in
            start.addingTimeInterval(elapsed).formatted(date: .abbreviated, time: .shortened)
        }
        let yAxis = AXNumericDataAxisDescriptor(
            title: mode == .used ? "Percent used" : "Percent remaining",
            range: yDomain,
            gridlinePositions: [0, 100]
        ) { value in
            "\(SafeNumber.int(value.rounded())) percent"
        }
        let data = series.filter { !$0.points.isEmpty }.map { item in
            AXDataSeriesDescriptor(name: item.name, isContinuous: true,
                                   dataPoints: item.points.map { AXDataPoint(x: $0.x, y: $0.y) })
        }
        return AXChartDescriptor(title: title, summary: summary, xAxis: xAxis, yAxis: yAxis,
                                 additionalAxes: [], series: data)
    }
}

#if os(macOS)
/// Reads the graph under the pointer, on hover and while it is dragged sideways. `chartXSelection`
/// follows only the hover on a Mac: the reading would stand still while the button is down.
private struct InspectionModifier: ViewModifier {
    let isOn: Bool
    @Binding var selection: Double?
    @Binding var scrubbing: Bool
    let keyedPointer: CGPoint?
    /// The time the pointer moved from, nil unless it was the pointer that moved, the one it reads now, and
    /// whether that is the side it left the plot by.
    let onHover: (Double?, Double?, Bool) -> Void
    let onScrub: ((Bool) -> Void)?
    @State private var hover = GraphHover()
    @State private var press = GraphDrag()
    @State private var overlay = WindowStaysPut.Reference()
    @GestureState private var dragging = false

    func body(content: Content) -> some View {
        content
            .chartOverlay { proxy in
                if isOn {
                    GeometryReader { geometry in
                        WindowStaysPut(onClose: {
                            end(keepingReading: false)
                            endHover()
                        }, reference: overlay)
                            .contentShape(Rectangle())
                            .onContinuousHover { phase in
                                guard !scrubbing else { return }
                                guard keyedPointer != NSEvent.mouseLocation else { return hover.end() }
                                switch phase {
                                case .active(let point): hovered(at: point, proxy, geometry)
                                case .ended: left(to: overlay.area?.pointer, proxy, geometry)
                                }
                            }
                            .simultaneousGesture(drag(proxy, geometry))
                    }
                }
            }
            // A cancelled drag never calls onEnded.
            .onChange(of: dragging) { _, active in
                if !active { end(keepingReading: false) }
            }
            // Nor does one whose graph gives way to "Not enough history yet" or a reset.
            .onDisappear {
                end(keepingReading: false)
                endHover()
            }
    }

    private func drag(_ proxy: ChartProxy, _ geometry: GeometryProxy) -> some Gesture {
        DragGesture(minimumDistance: GraphDrag.threshold)
            .updating($dragging) { _, state, _ in state = true }
            .onChanged { value in
                let starts = press.moved(x: value.translation.width, y: value.translation.height)
                guard press.isReading else { return }
                selection = elapsed(at: value.location, proxy, geometry)
                if starts {
                    hover.end()
                    scrubbing = true
                    onScrub?(true)
                }
            }
            .onEnded { value in
                // Still hovering after the button is let go: the next move takes over from here.
                end(keepingReading: reading(at: value.location, proxy, geometry) != nil)
            }
    }

    private func hovered(at point: CGPoint, _ proxy: ChartProxy, _ geometry: GeometryProxy) {
        guard let elapsed = reading(at: point, proxy, geometry) else { return left(to: point, proxy, geometry) }
        selection = elapsed
        onHover(moved(to: point, geometry).flatMap { self.elapsed(at: $0, proxy, geometry) }, elapsed, false)
    }

    private func moved(to point: CGPoint, _ geometry: GeometryProxy) -> CGPoint? {
        let from = hover.moved(to: point, graph: geometry.frame(in: .global), time: MonotonicTime.now)
        return NSEvent.pressedMouseButtons == 0 ? from : nil
    }

    /// Now can be at the plot's edge, where a quick pointer is only seen again outside.
    private func left(to point: CGPoint?, _ proxy: ChartProxy, _ geometry: GeometryProxy) {
        if let point, let from = moved(to: point, geometry), let plot = proxy.plotFrame.map({ geometry[$0] }),
           GraphHover.leftBySide(from: from, to: point, plot: plot) {
            onHover(elapsed(at: from, proxy, geometry), elapsed(at: point, proxy, geometry), true)
        }
        endHover()
    }

    private func endHover() {
        selection = nil
        hover.end()
        onHover(nil, nil, false)
    }

    private func reading(at point: CGPoint, _ proxy: ChartProxy, _ geometry: GeometryProxy) -> Double? {
        guard let anchor = proxy.plotFrame, geometry[anchor].contains(point) else { return nil }
        return elapsed(at: point, proxy, geometry)
    }

    /// The time under a point, held at the plot's ends when the pointer runs past them.
    private func elapsed(at point: CGPoint, _ proxy: ChartProxy, _ geometry: GeometryProxy) -> Double? {
        guard let anchor = proxy.plotFrame else { return nil }
        let plot = geometry[anchor]
        return proxy.value(atX: min(max(point.x - plot.minX, 0), plot.width), as: Double.self)
    }

    private func end(keepingReading: Bool) {
        guard press.end() else { return }
        scrubbing = false
        if !keepingReading { selection = nil }
        onScrub?(false)
    }
}

/// Keeps a press here from dragging the window by its background, and says when the window closes:
/// SwiftUI keeps the views of a closed window, so nothing else ends a drag it interrupts.
struct WindowStaysPut: NSViewRepresentable {
    var onClose: () -> Void = {}
    /// Takes the scrolling done over this view, where the scroll view isn't one of its superviews.
    var onScroll: ((NSEvent) -> Void)? = nil
    var reference: Reference? = nil

    @MainActor
    final class Reference { weak var area: Area? }

    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ view: Area, context: Context) {
        reference?.area = view
        view.onClose = onClose
        view.onScroll = onScroll
    }

    final class Area: NSView {
        var onClose: () -> Void = {}
        var onScroll: ((NSEvent) -> Void)?
        private var visibility: NSKeyValueObservation?

        override var isFlipped: Bool { true }
        /// Where the pointer is now, from the top left, also when it is outside.
        var pointer: CGPoint? { window.map { convert($0.mouseLocationOutsideOfEventStream, from: nil) } }
        override var mouseDownCanMoveWindow: Bool { false }
        /// As SwiftUI's own controls do: the click that activates the window also opens the graph.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func scrollWheel(with event: NSEvent) {
            if let onScroll { onScroll(event) } else { super.scrollWheel(with: event) }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            visibility = window?.observe(\.isVisible) { [weak self] window, _ in
                MainActor.assumeIsolated {
                    if !window.isVisible { self?.onClose() }
                }
            }
        }
    }
}
#else
/// Adds hover and drag reading only when wanted, so a graph that opens its
/// detail on click has no gesture competing for the click. Selection is
/// `chartXSelection` alone, as before haptics. A side gesture only reports
/// whether a horizontal drag is under way, for the haptic ticks; it never
/// selects or clears the selection.
private struct InspectionModifier: ViewModifier {
    let isOn: Bool
    @Binding var selection: Double?
    @Binding var scrubbing: Bool
    @State private var horizontal: Bool?
    @GestureState private var dragging = false

    func body(content: Content) -> some View {
        if isOn {
            content.chartXSelection(value: $selection)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 10)
                        .updating($dragging) { _, state, _ in state = true }
                        .onChanged { value in
                            if horizontal == nil {
                                horizontal = abs(value.translation.width) > abs(value.translation.height)
                            }
                            scrubbing = horizontal == true
                        }
                        .onEnded { _ in end() }
                )
                // A cancelled drag (for example a page scroll taking over) never calls onEnded.
                .onChange(of: dragging) { _, active in
                    if !active { end() }
                }
        } else {
            content
        }
    }

    private func end() {
        horizontal = nil
        scrubbing = false
    }
}
#endif

private struct ChartDescriptorModifier: ViewModifier {
    let descriptor: UsageChartDescriptor?

    func body(content: Content) -> some View {
        if let descriptor {
            content.accessibilityChartDescriptor(descriptor)
        } else {
            content
        }
    }
}

/// The once-per-screen key to the graph's lines.
struct UsageGraphLegend: View {
    var body: some View {
        Text(UsageGraphText.legend)
            .brandFont(.meta)
            .foregroundStyle(Brand.inkSecondary)
    }
}

#Preview {
    let now = Date.now
    let window = UsageWindow(id: "five_hour", kind: "session", label: "5-hour", percent: 42,
                             resetsAt: now.addingTimeInterval(2.5 * 3_600), windowSeconds: 18_000)
    let samples = stride(from: 0.0, through: 150, by: 10).map { minute in
        UsageSample(date: now.addingTimeInterval(-(150 - minute) * 60), percent: minute / 150 * 42)
    }
    return VStack(spacing: 32) {
        UsageChartView(window: window, providerID: "claude", samples: samples, now: now, isCompact: true, showsHeader: true)
        UsageChartView(window: window, providerID: "claude", mode: .remaining, samples: samples, now: now)
    }
    .padding()
    .background(Brand.ground)
}
