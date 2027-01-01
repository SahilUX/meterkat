import AppKit
import SwiftUI

// The pieces the popover and the main window share: connection status,
// provider headings, the clickable graph, the next-limit notice, a window's
// detail and the brand button styles. `docs/design-system.md` is the spec.

// MARK: - Selection

/// A window whose detail is open. The detail looks the window up again on
/// every refresh, so it stays current while it's open.
struct WindowSelection: Identifiable, Hashable {
    var providerKey: String
    var windowID: String

    var id: String { "\(providerKey)|\(windowID)" }
}

/// A provider account whose API costs and tokens sheet is open.
struct CostSelection: Identifiable, Hashable {
    var providerKey: String

    var id: String { providerKey }
}

// MARK: - Freshness

/// How fresh one provider's numbers are.
struct ProviderFreshness {
    /// "Updated 2 min ago" or "Cached · 12 min ago".
    var text: String?
    /// The numbers are a saved copy, not a live reading.
    var isCached: Bool
    /// When the numbers were read, for spoken summaries.
    var updatedAt: Date?

    /// Only cached numbers add a note to each graph's reset line.
    var graphNote: String? { isCached ? text : nil }
}

extension CompanionModel {
    /// The companion can't be reached, but the last snapshot is still on screen.
    var isShowingCachedData: Bool {
        guard snapshot != nil else { return false }
        switch state {
        case .offline, .failed, .notInstalled: return true
        case .online, .connecting: return false
        }
    }

    func freshness(for provider: ProviderUsage, now: Date) -> ProviderFreshness {
        if isShowingCachedData {
            let date = provider.fetchedAt ?? lastUpdated
            return ProviderFreshness(text: date.map { "Cached · \(Freshness.age(since: $0, now: now))" } ?? "Cached",
                                     isCached: true, updatedAt: date)
        }
        if provider.isStale {
            return ProviderFreshness(text: provider.fetchedAt.map { "Cached · \(Freshness.age(since: $0, now: now))" } ?? "Cached",
                                     isCached: true, updatedAt: provider.fetchedAt)
        }
        let date = provider.fetchedAt ?? lastUpdated
        return ProviderFreshness(text: date.map { "Updated \(Freshness.age(since: $0, now: now))" },
                                 isCached: false, updatedAt: date)
    }

    func provider(key: String) -> ProviderUsage? {
        providers.first { $0.identityKey == key }
    }

    /// Whether more than one account of this provider is on screen, so the
    /// heading needs the account to tell them apart.
    func hasSeveralAccounts(_ provider: ProviderUsage) -> Bool {
        providers.filter { $0.id == provider.id }.count > 1
    }

    /// The window projected to run out soonest across every provider, when
    /// the forecast says one will run out before it resets.
    func nextLimit(now: Date) -> NextLimit? {
        struct Key {
            var provider: ProviderUsage
            var window: UsageWindow
        }
        var items: [(id: Key, projection: UsageProjection?)] = []
        for provider in providers where provider.isOK {
            for window in provider.windows {
                items.append((Key(provider: provider, window: window),
                              projection(provider: provider.identityKey, window: window, now: now)))
            }
        }
        guard let best = UsageProjection.earliestRunOut(items) else { return nil }
        let title = best.id.window.displayTitle(providerID: best.id.provider.id)
        let named = "\(best.id.provider.numberedName) \(UsageGraphText.spokenWindowName(title))"
        guard let lines = best.projection.bannerLines(title: named, windowSeconds: best.id.window.windowSeconds)
        else { return nil }
        return NextLimit(selection: WindowSelection(providerKey: best.id.provider.identityKey, windowID: best.id.window.id),
                         headline: lines.headline, detail: lines.detail)
    }
}

// MARK: - Connection status

/// "Connected" with an amber dot, "Cached · 12 min ago", or what's wrong,
/// in words with an icon. Colour never carries the state alone.
struct ConnectionStatus: View {
    @EnvironmentObject private var model: CompanionModel
    var now: Date = .now

    var body: some View {
        HStack(spacing: 6) {
            switch model.state {
            case .online:
                Circle()
                    .fill(Brand.amber)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text("Connected").foregroundStyle(Brand.ink)
            case .connecting where model.snapshot == nil:
                ProgressView().controlSize(.mini).accessibilityHidden(true)
                Text("Connecting").foregroundStyle(Brand.inkSecondary)
            case .connecting:
                Text("Connecting").foregroundStyle(Brand.inkSecondary)
            default:
                if model.isShowingCachedData, let updated = model.lastUpdated {
                    Text("Cached · \(Freshness.age(since: updated, now: now))").foregroundStyle(Brand.inkSecondary)
                } else {
                    Image(systemName: problemSymbol).accessibilityHidden(true)
                    Text(problemText)
                }
            }
        }
        .brandFont(.meta)
        .foregroundStyle(Brand.ink)
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    private var problemSymbol: String {
        model.state == .notInstalled ? "exclamationmark.triangle" : "bolt.horizontal.circle"
    }

    private var problemText: String {
        switch model.state {
        case .notInstalled: return "Meterkat setup incomplete"
        case .failed: return "Meterkat error"
        default: return "Can't connect to Meterkat"
        }
    }
}

// MARK: - Provider heading

/// The provider's logo in ink, its name, and a meta line with the plan,
/// "Untested" and freshness. Stacked in the popover, one line in the window.
struct ProviderHeader: View {
    let provider: ProviderUsage
    var freshness: String?
    var showsAccount = false
    var stacked = true
    @ScaledMetric(relativeTo: .title3) private var logoSize: CGFloat = 16

    var body: some View {
        Group {
            if stacked {
                HStack(alignment: .center, spacing: 8) {
                    logo
                    VStack(alignment: .leading, spacing: 1) {
                        name
                        if let meta { metaText(meta) }
                    }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    HStack(alignment: .center, spacing: 8) { logo; name }
                    if let meta { metaText(meta) }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var logo: some View {
        ProviderLogo(providerID: provider.id)
            .frame(width: stacked ? logoSize : logoSize * 1.25, height: stacked ? logoSize : logoSize * 1.25)
            .accessibilityHidden(true)
    }

    private var name: some View {
        HStack(alignment: .center, spacing: 6) {
            Text(provider.name)
                .brandFont(.section)
                .foregroundStyle(Brand.ink)
                .lineLimit(1)
            if let number = provider.accountNumber { AccountBadge(number: number) }
        }
    }

    private func metaText(_ meta: String) -> some View {
        Text(meta)
            .brandFont(.meta)
            .foregroundStyle(Brand.inkSecondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .help(provider.isUntested ? "Untested against real accounts. Numbers may be wrong." : "")
    }

    private var meta: String? {
        var parts: [String] = []
        if let plan = provider.planLabel, !provider.name.localizedCaseInsensitiveContains(plan) { parts.append(plan) }
        if showsAccount, let account = provider.account { parts.append(account) }
        if provider.isUntested { parts.append("Untested") }
        if let freshness { parts.append(freshness) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// The provider, and which account of it, over a sheet's title.
struct SheetProviderLabel: View {
    let provider: ProviderUsage

    var body: some View {
        HStack(spacing: 6) {
            ProviderLogo(providerID: provider.id)
                .frame(width: 14, height: 14)
                .accessibilityHidden(true)
            Text(provider.name)
                .brandFont(.label)
                .foregroundStyle(Brand.ink)
            if let number = provider.accountNumber { AccountBadge(number: number) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Why a provider has no numbers: signed out, no plan, or an error. Words
/// and an icon in ink, never colour alone.
struct ProviderProblem: View {
    let provider: ProviderUsage
    var lineLimit: Int? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(Brand.ink)
                .accessibilityHidden(true)
            Text(verbatim: message)
                .brandFont(.body)
                .foregroundStyle(Brand.ink)
                .lineLimit(lineLimit)
                .fixedSize(horizontal: false, vertical: true)
                .help(provider.error ?? "")
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch provider.status {
        case "not_signed_in": return "person.crop.circle.badge.xmark"
        case "no_plan": return "minus.circle"
        default: return "exclamationmark.triangle"
        }
    }

    /// The companion's words, with Markdown code ticks dropped: a code span
    /// would set the command in a larger monospaced face mid-sentence.
    private var message: String {
        rawMessage.replacingOccurrences(of: "`", with: "")
    }

    private var rawMessage: String {
        switch provider.status {
        case "not_signed_in": return provider.error ?? "Not signed in."
        case "no_plan": return provider.error ?? "This account has no plan with usage limits."
        default: return provider.error ?? "Usage unavailable."
        }
    }
}

/// Usage the companion re-served after a sign-in expired, with the reason.
struct ProviderStaleNote: View {
    let provider: ProviderUsage

    var body: some View {
        StaleNote(provider: provider)
            .brandFont(.meta)
            .foregroundStyle(Brand.ink)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Graph

/// One window's graph with its header. A click, Space or Return opens the
/// window's detail, and hovering or a sideways drag over the plot reads past values; VoiceOver reads it as one button with the spoken summary.
struct WindowGraph: View {
    @EnvironmentObject private var model: CompanionModel
    let provider: ProviderUsage
    let window: UsageWindow
    let mode: BarMode
    let now: Date
    var chartHeight: CGFloat
    let freshness: ProviderFreshness
    let onOpen: () -> Void
    @State private var scrubbing = false
    @State private var key: UsageChartView.ForwardedKey?

    var body: some View {
        Button {
            if !scrubbing { onOpen() }
        } label: {
            UsageChartView(
                window: window,
                providerID: provider.id,
                mode: mode,
                samples: model.samples(provider: provider.identityKey, window: window.id),
                now: now,
                predictionData: model.prediction(provider: provider.identityKey, window: window.id),
                isCompact: true,
                compactChartHeight: chartHeight,
                showsHeader: true,
                providerName: provider.numberedName,
                updatedAt: freshness.updatedAt,
                isCached: freshness.isCached,
                freshness: freshness.graphNote,
                inspectable: false,
                onScrub: { active in
                    if active {
                        scrubbing = true
                    } else {
                        // The button acts on the same mouse-up, before or after this.
                        DispatchQueue.main.async { scrubbing = false }
                    }
                },
                forwardedKey: key
            )
            .redrawnOnlyOnScreen()
            .contentShape(Rectangle())
        }
        .buttonStyle(GraphButtonStyle(dimsWhenPressed: !scrubbing))
        // One stop, not two, when "Keyboard navigation" is on.
        .focusable(false)
        .keyboardStop(onFocus: { if !$0 { key = nil } }, action: onOpen)
        .onKeyPress(keys: UsageChartView.readingKeys, phases: [.down, .repeat]) { press in
            key = .init(press: press)
            return .handled
        }
        .accessibilityHint("Opens the details")
        .help("Show details")
    }
}

/// No chrome; dims a touch while pressed so the click registers.
struct GraphButtonStyle: ButtonStyle {
    var dimsWhenPressed = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed && dimsWhenPressed ? 0.6 : 1)
    }
}

// MARK: - Next-limit notice

struct NextLimit: Equatable {
    var selection: WindowSelection
    /// "Claude weekly limit runs out Wed, 6 PM"
    var headline: String
    /// "27 hr before it resets. Slow to ~11 pts a day to make it."
    var detail: String
}

/// The amber block that names the window running out first. Ink text on
/// amber, a 12 pt corner and no stripe. A click opens that window's detail.
struct NextLimitNotice: View {
    let notice: NextLimit
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(notice.headline).brandFont(.label)
                    Text(notice.detail).brandFont(.meta)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .imageScale(.small)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Brand.onAmber)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Brand.amber, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .keyButtonStyle(GraphButtonStyle(), ring: 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(notice.headline). \(notice.detail)")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the details")
    }
}

// MARK: - Window detail

/// One window in full: the number at detail size, the graph with its axes,
/// then the reset, pace against even pace, the forecast and its basis, and
/// freshness. No money or token figures. Done (Return or Escape) closes it.
struct WindowDetailView: View {
    @EnvironmentObject private var model: CompanionModel
    let selection: WindowSelection
    let mode: BarMode
    /// A fixed clock for the render previews; live otherwise.
    var snapshotDate: Date?
    /// The popover has no room to scroll inside a scroll, and needs none.
    var scrolls = true
    let onDone: () -> Void

    @Environment(\.brandContext) private var context

    var body: some View {
        VStack(spacing: 0) {
            if scrolls {
                ScrollView { content }
            } else {
                // The popover sizes itself to this height while the detail is open.
                content.reportHeight(DetailHeightKey.self)
                Spacer(minLength: 0)
            }
            doneButton
                .keyboardShortcut(.defaultAction)
                .padding(margin)
                .reportHeight(DetailHeightKey.self)
                .background {
                    // Escape closes it too.
                    Button("Close", action: onDone)
                        .keyboardShortcut(.cancelAction)
                        .opacity(0)
                        .focusable(false)
                        .accessibilityHidden(true)
                }
        }
        .background(Brand.ground)
    }

    private var margin: CGFloat { context == .macPopover ? 16 : 24 }

    /// Full width in the narrow popover; bottom-trailing in the window's sheet, as on the Mac.
    @ViewBuilder
    private var doneButton: some View {
        if context == .macPopover {
            Button("Done", action: onDone).keyButtonStyle(PrimaryButtonStyle(), ring: 26)
        } else {
            HStack {
                Spacer()
                Button("Done", action: onDone).keyButtonStyle(InkButtonStyle(), ring: 26)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        Group {
            if let snapshotDate {
                body(now: snapshotDate)
            } else {
                OnScreenMinutes { body(now: $0) }
            }
        }
        .padding([.horizontal, .top], margin)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func body(now: Date) -> some View {
        if let provider = model.provider(key: selection.providerKey),
           let window = provider.windows.first(where: { $0.id == selection.windowID }) {
            details(provider: provider, window: window, now: now)
        } else {
            Text("This limit isn't reported any more.")
                .brandFont(.body)
                .foregroundStyle(Brand.inkSecondary)
        }
    }

    private func details(provider: ProviderUsage, window: UsageWindow, now: Date) -> some View {
        let freshness = model.freshness(for: provider, now: now)
        let projection = model.projection(provider: provider.identityKey, window: window, now: now)
        let title = window.displayTitle(providerID: provider.id)
        let used = window.isReset(at: now) ? 0 : max(window.percent, 0)
        return VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                SheetProviderLabel(provider: provider)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title)
                        .brandFont(.title)
                        .foregroundStyle(Brand.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(UsageFormat.percent(mode.value(used: used)))
                            .brandFont(.number, prominent: true)
                            .contentTransition(.numericText())
                        Text(mode.suffix)
                            .brandFont(.body)
                            .foregroundStyle(Brand.inkSecondary)
                    }
                    .foregroundStyle(Brand.ink)
                    .fixedSize()
                    .accessibilityElement(children: .combine)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                UsageChartView(
                    window: window,
                    providerID: provider.id,
                    mode: mode,
                    samples: model.samples(provider: provider.identityKey, window: window.id),
                    now: now,
                    predictionData: model.prediction(provider: provider.identityKey, window: window.id),
                    isCompact: true,
                    compactChartHeight: context == .macPopover ? 150 : 220,
                    providerName: provider.numberedName,
                    updatedAt: freshness.updatedAt,
                    isCached: freshness.isCached,
                    showsOutlook: false
                )
                .redrawnOnlyOnScreen()
                UsageGraphLegend()
            }

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 16) {
                fact("Resets", resetText(window, now: now))
                fact("Pace", paceText(window, mode: mode, now: now).headline,
                     detail: paceText(window, mode: mode, now: now).detail)
                fact("Forecast", forecast(projection, window: window).headline,
                     detail: forecast(projection, window: window).detail)
                fact("Updated", updatedText(freshness), detail: provider.isStale ? provider.error : nil)
            }
        }
    }

    private func fact(_ label: String, _ value: String, detail: String? = nil) -> some View {
        GridRow {
            Text(label)
                .brandFont(.meta)
                .foregroundStyle(Brand.inkSecondary)
                .gridColumnAlignment(.leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(value)
                    .brandFont(.body)
                    .foregroundStyle(Brand.ink)
                if let detail {
                    Text(detail)
                        .brandFont(.meta)
                        .foregroundStyle(Brand.inkSecondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    /// "4 min ago" or "Cached · 12 min ago": the row already says "Updated".
    private func updatedText(_ freshness: ProviderFreshness) -> String {
        guard let text = freshness.text else { return "Not yet" }
        guard text.hasPrefix("Updated ") else { return text }
        let rest = text.dropFirst("Updated ".count)
        return rest.prefix(1).uppercased() + rest.dropFirst()
    }

    private func resetText(_ window: UsageWindow, now: Date) -> String {
        guard let resetsAt = window.resetsAt else { return "No reset time reported" }
        guard resetsAt > now else { return "This window has reset" }
        let line = UsageGraphText.resetLine(resetsAt: resetsAt, now: now) ?? ""
        return line.hasPrefix("Resets ") ? String(line.dropFirst("Resets ".count)) : line
    }

    /// "12 points under even pace" and "Even pace by now: 45% used".
    private func paceText(_ window: UsageWindow, mode: BarMode, now: Date) -> (headline: String, detail: String?) {
        guard let delta = window.paceDelta(at: now), let elapsed = window.elapsedFraction(at: now) else {
            return ("Not known for this window", nil)
        }
        let even = mode.value(used: elapsed * 100)
        let detail = "Even pace by now: \(UsageFormat.percent(even)) \(mode.suffix)"
        return (PaceHint.headline(delta: delta), detail)
    }

    private func forecast(_ projection: UsageProjection?, window: UsageWindow) -> (headline: String, detail: String?) {
        guard let projection else { return ("Not enough history for a forecast yet", nil) }
        if let outlook = projection.detailOutlook(windowSeconds: window.windowSeconds) {
            return (outlook.headline, "\(outlook.detail) \(projection.basisDescription).")
        }
        return (projection.outlookText, "\(projection.basisDescription).")
    }
}

/// The popover detail's own height (its content plus Done), so the popover
/// can grow to fit it.
struct DetailHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value += nextValue() }
}

// MARK: - Buttons

/// The one primary action on a screen: an ink fill with ground-coloured
/// text on one line, full width.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brandFont(.label)
            .lineLimit(1)
            .foregroundStyle(Brand.ground)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(Brand.ink.opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.3),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// A secondary action: plain ink text, no outline or fill.
struct PlainActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brandFont(.label)
            .foregroundStyle(Brand.ink)
            .opacity(isEnabled ? (configuration.isPressed ? 0.55 : 1) : 0.35)
            // Hover: a wash just outside the text, so the layout doesn't move.
            .background {
                if hovering && isEnabled {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(configuration.isPressed ? MacChrome.washStrong : MacChrome.wash)
                        .padding(.horizontal, -6)
                        .padding(.vertical, -3)
                }
            }
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

extension View {
    /// Fades scrolling content under a fixed bar on macOS 26 and later.
    @ViewBuilder
    func softScrollEdges() -> some View {
        if #available(macOS 26.0, *) {
            scrollEdgeEffectStyle(.soft, for: .all)
        } else {
            self
        }
    }
}
