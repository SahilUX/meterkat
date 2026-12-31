import SwiftUI
import WidgetKit

// Widget layouts as plain views: everything they draw comes in through their
// properties, so the widget extension and the app's DEBUG widget gallery
// render exactly the same thing. `docs/design-system.md` is the spec: ink on
// white or #111111, the leading value in Archivo, no bars and no boxes.
// In accented, vibrant and tinted modes the system's own colours replace the
// brand ones, so the system's tint reads on every wallpaper.

// MARK: - Family

/// The sizes the layouts draw for. Mirrors `WidgetFamily`, which only the
/// widget extension can read from the environment.
enum WidgetLayoutFamily: String, CaseIterable, Identifiable {
    case small
    case medium
    case large
    case accessoryRectangular
    case accessoryCircular
    case accessoryInline

    var id: String { rawValue }

    /// Lock Screen families, which render in vibrant (monochrome) mode.
    var isAccessory: Bool {
        switch self {
        case .small, .medium, .large: return false
        case .accessoryRectangular, .accessoryCircular, .accessoryInline: return true
        }
    }

    /// Size on an iPhone 13, in points.
    var size: CGSize {
        switch self {
        case .small: return CGSize(width: 158, height: 158)
        case .medium: return CGSize(width: 338, height: 158)
        case .large: return CGSize(width: 338, height: 354)
        case .accessoryRectangular: return CGSize(width: 160, height: 72)
        case .accessoryCircular: return CGSize(width: 72, height: 72)
        case .accessoryInline: return CGSize(width: 234, height: 26)
        }
    }

    var label: String {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        case .accessoryRectangular: return "Rectangular"
        case .accessoryCircular: return "Circular"
        case .accessoryInline: return "Inline"
        }
    }
}

extension View {
    /// Widgets have fixed frames, so text stops growing at xLarge, as the
    /// system's own widgets do; past that, layouts would clip or truncate.
    func widgetDynamicTypeLimit() -> some View {
        dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// Primary text: `ink` in full colour, the system's primary style in
    /// accented, vibrant and tinted modes.
    func widgetInk() -> some View { modifier(WidgetTone(tone: .ink)) }

    /// Secondary text: `inkSecondary` in full colour, the system's secondary style otherwise.
    func widgetSecondary() -> some View { modifier(WidgetTone(tone: .secondary)) }
}

private struct WidgetTone: ViewModifier {
    enum Tone { case ink, secondary }

    let tone: Tone
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var style: AnyShapeStyle {
        if renderingMode == .fullColor {
            return AnyShapeStyle(tone == .ink ? Brand.ink : Brand.inkSecondary)
        }
        return AnyShapeStyle(tone == .ink ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.secondary)
    }

    func body(content: Content) -> some View {
        content.foregroundStyle(style)
    }
}

/// Full colour keeps provider branding; accented and vibrant modes inherit system styling.
struct WidgetProviderLogo: View {
    let providerID: String
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        ProviderLogo(providerID: providerID, brandColored: renderingMode == .fullColor)
            .widgetAccentable()
    }
}

// MARK: - Building blocks

/// The leading value: Archivo display face with a small "used" / "left" on
/// the same baseline. Never wraps.
struct WidgetValue: View {
    let text: String
    let suffix: String?
    var prominent = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(text)
                .brandFont(.number, prominent: prominent)
                .widgetInk()
                .widgetAccentable()
            if let suffix {
                Text(suffix)
                    .brandFont(.meta)
                    .widgetSecondary()
            }
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// A small amber dot: the leading provider's marker. Never carries meaning
/// alone; its row says which provider it is.
struct WidgetAmberDot: View {
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        Circle()
            .fill(renderingMode == .fullColor ? AnyShapeStyle(Brand.amber) : AnyShapeStyle(HierarchicalShapeStyle.primary))
            .frame(width: 7, height: 7)
            .widgetAccentable()
            .accessibilityHidden(true)
    }
}

/// Provider logo and name on one line; the optional second line names the window.
private struct WidgetTitle: View {
    let providerID: ProviderID
    let name: String
    /// The account and the window, when the provider has several accounts.
    var usage: ProviderUsage?
    var windowName: String?
    var shortWindowName: String?
    var isLeading = false
    var hidden = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
                WidgetProviderLogo(providerID: providerID.rawValue)
                    .frame(width: 14, height: 14)
                    .widgetInk()
                    .accessibilityHidden(true)
                Text(name)
                    .brandFont(.label)
                    .widgetInk()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if isLeading { WidgetAmberDot() }
                Spacer(minLength: 2)
                WidgetMoreBadge(count: hidden)
            }
            if let account = usage?.shortAccount(14) {
                ViewThatFits(in: .horizontal) {
                    accountLine(account, windowName)
                    accountLine(account, shortWindowName)
                    accountLine(usage?.shortAccount(8) ?? account, shortWindowName)
                }
                .lineLimit(1)
            } else if let windowName {
                Text(windowName)
                    .brandFont(.meta)
                    .widgetSecondary()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
    }
}

private extension WidgetTitle {
    func accountLine(_ account: String, _ window: String?) -> some View {
        HStack(spacing: 0) {
            Text(account).brandFont(.meta).widgetInk()
            if let window { Text(" · \(window)").brandFont(.meta).widgetSecondary() }
        }
    }
}

/// One compact line for a window: its short name, the reset countdown and the value.
private struct WidgetWindowRow: View {
    let window: UsageWindow
    let mode: BarMode
    let date: Date
    var showsCountdown = true
    var prefix = ""
    var dense = false

    var body: some View {
        // The countdown goes first when the row runs out of width, so the value stays readable.
        ViewThatFits(in: .horizontal) {
            if showsCountdown, window.resetsAt != nil {
                line(countdown: true)
            }
            line(countdown: false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(WidgetText.windowName(window, providerID: nil))
        .accessibilityValue(UsageGraphText.spokenValue(usedPercent: window.reportedPercent(at: date), mode: mode))
    }

    private func line(countdown: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(prefix + WidgetText.shortLabel(window))
                .brandFont(.meta)
                .widgetSecondary()
                .lineLimit(1)
            Spacer(minLength: 4)
            if countdown {
                Text(WidgetText.countdown(window, at: date))
                    .brandFont(.meta)
                    .widgetSecondary()
                    .lineLimit(1)
            }
            Text(WidgetText.value(window, mode: mode, at: date))
                .brandFont(dense ? .meta : .label)
                .widgetInk()
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 38, alignment: .trailing)
        }
    }
}

struct WidgetNotPairedView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "link")
                .widgetInk()
                .accessibilityHidden(true)
            Text(WidgetText.notPaired)
                .brandFont(.body)
                .widgetInk()
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// "+2": windows that didn't fit, so a cut-off list doesn't look complete.
struct WidgetMoreBadge: View {
    let count: Int
    var fontSize: CGFloat? = nil
    /// "+2 more" instead of "+2", where nothing else says what it counts.
    var spelledOut = false

    var body: some View {
        if count > 0 {
            Group {
                if let fontSize {
                    // Complications keep the system font at the size of their line.
                    Text(spelledOut ? "+\(count) more" : "+\(count)")
                        .font(.system(size: fontSize, weight: .medium))
                } else {
                    Text(spelledOut ? "+\(count) more" : "+\(count)")
                        .brandFont(.meta)
                }
            }
                .widgetSecondary()
                .accessibilityLabel("\(count) more")
        }
    }
}

struct WidgetMessageView: View {
    let text: String

    var body: some View {
        Text(text)
            .brandFont(.body)
            .widgetSecondary()
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// A line of metadata: "Resets in 2h 10m", "Cached · 12 min ago".
private struct WidgetMetaLine: View {
    let text: String

    var body: some View {
        Text(text)
            .brandFont(.meta)
            .widgetSecondary()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }
}

/// A window's short label ("2.5 Flash-Lite"), or its tiny one ("Lite") when
/// the short one doesn't fit.
private struct WidgetWindowLabel: View {
    let window: UsageWindow

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(WidgetText.shortLabel(window))
            Text(WidgetText.tinyLabel(window))
                .minimumScaleFactor(0.8)
        }
        .lineLimit(1)
    }
}

/// The leading provider's value block: provider and window, the value, the
/// reset line and, for a cached reading, its age.
private struct WidgetLeadBlock: View {
    let id: ProviderID
    let usage: ProviderUsage?
    let window: UsageWindow
    let mode: BarMode
    let date: Date
    let generatedAt: Date?
    let isStale: Bool
    var prominent = false
    var showsCache = true
    var isLeading = false
    var hidden = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetTitle(providerID: id, name: WidgetText.providerName(id, usage), usage: usage,
                        windowName: WidgetText.windowName(window, providerID: id), shortWindowName: WidgetText.shortLabel(window),
                        isLeading: isLeading, hidden: hidden)
            Spacer(minLength: 4)
            WidgetValue(text: WidgetText.value(window, mode: mode, at: date),
                        suffix: WidgetText.valueSuffix(mode), prominent: prominent)
            WidgetMetaLine(text: UsageFormat.resetText(window, now: date))
            if showsCache, isStale, let generatedAt {
                WidgetMetaLine(text: WidgetText.cacheAge(since: generatedAt, now: date))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(WidgetText.spoken(provider: spokenProvider(id, usage), window: window,
                                              title: WidgetText.windowName(window, providerID: id), mode: mode,
                                              generatedAt: generatedAt, isStale: isStale, now: date)
                            + (hidden > 0 ? ", \(hidden) more" : ""))
    }
}

private func spokenProvider(_ id: ProviderID, _ usage: ProviderUsage?) -> String {
    let name = WidgetText.providerName(id, usage)
    return usage?.spokenName(name) ?? name
}

// MARK: - Usage Limit (one window, configurable)

/// One provider window: the value in Archivo on the Home Screen, a gauge,
/// text rows or one line of text on the Lock Screen.
struct SingleLimitWidgetLayout: View {
    let family: WidgetLayoutFamily
    let snapshot: UsageSnapshot?
    let provider: ProviderID
    let slot: WindowSlot
    let date: Date
    let settings: UsageSettings
    let isStale: Bool
    var isPaired = true

    private var usage: ProviderUsage? { snapshot?.provider(provider) }
    private var cachedAt: Date? { WidgetText.cachedAt([usage], snapshot: snapshot, isStale: isStale) }
    private var isEnabled: Bool { settings.isEnabled(provider.rawValue) && usage?.status != ProviderUsage.accountHidden }
    /// Nil when the provider is turned off in the app, even if the companion reports it.
    private var window: UsageWindow? { isEnabled ? usage?.widgetWindow(for: slot) : nil }
    private var mode: BarMode { settings.barMode }
    /// The chosen slot's names, or the window's own when another window stands in for it.
    private var longLabel: String { WidgetText.longLabel(slot: slot, window: window) }
    private var shortLabel: String { window.map { WidgetText.shortLabel($0) } ?? slot.shortLabel }
    private var tinyLabel: String { window.map { WidgetText.tinyLabel($0) } ?? WidgetText.tinyLabel(slot) }

    private var reason: String {
        guard isEnabled else { return WidgetText.turnedOff }
        return WidgetText.unavailable(snapshot: snapshot, usage: usage)
    }

    /// Stands in for the value when there's no window to show.
    private var placeholderValue: String {
        isEnabled ? "N/A" : "Off"
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular: circular
            case .accessoryRectangular: rectangular
            case .accessoryInline: inline
            case .small, .medium, .large: home
            }
        }
        .brandContext(.widget)
        .widgetDynamicTypeLimit()
    }

    @ViewBuilder
    private var home: some View {
        if !isPaired {
            WidgetNotPairedView()
        } else if let window {
            WidgetLeadBlock(id: provider, usage: usage, window: window, mode: mode, date: date,
                            generatedAt: cachedAt, isStale: cachedAt != nil)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                WidgetTitle(providerID: provider, name: WidgetText.providerName(provider, usage), usage: usage,
                            windowName: longLabel, shortWindowName: shortLabel)
                Spacer(minLength: 4)
                WidgetValue(text: placeholderValue, suffix: nil)
                WidgetMetaLine(text: reason)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// Capacity gauge around the provider logo, the number and the limit.
    @ViewBuilder
    private var circular: some View {
        if !isPaired {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "link")
            }
        } else if let window {
            let used = window.reportedPercent(at: date)
            Gauge(value: min(mode.value(used: used), 100), in: 0...100) {
                Text(tinyLabel)
            } currentValueLabel: {
                VStack(spacing: 0) {
                    HStack(spacing: 1) {
                        WidgetProviderLogo(providerID: provider.rawValue)
                            .frame(width: 11, height: 11)
                        if let number = usage?.accountNumber {
                            Text("\(number)").font(.system(size: 9, weight: .bold))
                        }
                    }
                    Text(UsageFormat.percent(mode.value(used: used)).replacingOccurrences(of: "%", with: ""))
                        .font(.system(size: 17, weight: .semibold))
                        .monospacedDigit()
                    HStack(spacing: 1) {
                        if cachedAt != nil {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 7, weight: .semibold))
                        }
                        Text(tinyLabel)
                            .font(.system(size: 9, weight: .medium))
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .widgetAccentable()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(spokenProvider(provider, usage)) \(longLabel)")
            .accessibilityValue(UsageGraphText.spokenValue(usedPercent: used, mode: mode)
                                + (cachedAt == nil ? "" : ", cached"))
        } else {
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 1) {
                    WidgetProviderLogo(providerID: provider.rawValue)
                        .frame(width: 16, height: 16)
                    Text(placeholderValue)
                        .font(.system(size: 11, weight: .semibold))
                }
            }
        }
    }

    /// Provider and window, the value and its reset, in the system font.
    @ViewBuilder
    private var rectangular: some View {
        if !isPaired {
            Text(WidgetText.notPaired)
                .font(.system(size: 13))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            AccessoryLimitRectangular(provider: provider, usage: usage, window: window, others: [],
                                      mode: mode, date: date, generatedAt: cachedAt,
                                      isStale: cachedAt != nil, reason: reason, placeholder: placeholderValue)
        }
    }

    /// Text only: inline widgets can't draw shapes. The longest variant
    /// that fits wins.
    @ViewBuilder
    private var inline: some View {
        if !isPaired {
            Text("\(AppConstants.appName): not paired")
        } else if let window {
            let value = WidgetText.summaryPercent(window, mode: mode, at: date)
            let countdown = WidgetText.countdown(window, at: date)
            // Every variant of a cached reading says so, whichever one fits.
            let cached = cachedAt == nil ? "" : " · cached"
            ViewThatFits {
                if let account = usage?.shortAccount(14), let number = usage?.accountNumber {
                    Text("\(provider.displayName) \(account) \(shortLabel) \(value) · \(countdown)\(cached)")
                    Text("\(provider.displayName) \(account) \(shortLabel) \(value)\(cached)")
                    Text("\(provider.displayName) #\(number) \(shortLabel) \(value)\(cached)")
                    Text("#\(number) \(shortLabel) \(value)\(cached)")
                }
                Text("\(provider.displayName) \(shortLabel) \(value) · \(countdown)\(cached)")
                Text("\(provider.displayName) \(shortLabel) \(value)\(cached)")
                Text(cached.isEmpty ? "\(shortLabel) \(value) · \(countdown)" : "\(shortLabel) \(value)\(cached)")
            }
        } else {
            Text("\(provider.displayName) \(shortLabel) \(placeholderValue)")
        }
    }
}

/// The Lock Screen rectangular widget: "Claude · 5-hour limit", the value and
/// its reset, then (Provider Limits) the provider's other windows on one line.
/// System font; the system tints it.
private struct AccessoryLimitRectangular: View {
    let provider: ProviderID
    let usage: ProviderUsage?
    let window: UsageWindow?
    let others: [UsageWindow]
    let mode: BarMode
    let date: Date
    let generatedAt: Date?
    let isStale: Bool
    let reason: String
    let placeholder: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let window {
                HStack(spacing: 4) {
                    WidgetProviderLogo(providerID: provider.rawValue)
                        .frame(width: 12, height: 12)
                        .accessibilityHidden(true)
                    if let account = usage?.shortAccount(14) {
                        ViewThatFits(in: .horizontal) {
                            Text("\(WidgetText.providerName(provider, usage)) · \(account) · \(WidgetText.tinyLabel(window))")
                            Text("\(account) · \(WidgetText.tinyLabel(window))")
                                .minimumScaleFactor(0.7)
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    } else {
                        Text("\(WidgetText.providerName(provider, usage)) · \(WidgetText.windowName(window, providerID: provider))")
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                .widgetAccentable()
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(WidgetText.value(window, mode: mode, at: date))
                        .font(.system(size: 22, weight: .bold))
                        .monospacedDigit()
                        .widgetAccentable()
                    Text(WidgetText.valueSuffix(mode))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Text(WidgetText.resetAndCache(window, generatedAt: generatedAt, isStale: isStale, now: date))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if !others.isEmpty {
                    Text(others.map { "\(WidgetText.tinyLabel($0)) \(WidgetText.value($0, mode: mode, at: date))" }
                        .joined(separator: " · "))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else {
                HStack(spacing: 4) {
                    WidgetProviderLogo(providerID: provider.rawValue)
                        .frame(width: 12, height: 12)
                        .accessibilityHidden(true)
                    Text(usage?.shortAccount(14) ?? WidgetText.providerName(provider, usage))
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                }
                Text(placeholder)
                    .font(.system(size: 26, weight: .bold))
                Text(reason)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(window.map {
            WidgetText.spoken(provider: spokenProvider(provider, usage), window: $0,
                              title: WidgetText.windowName($0, providerID: provider), mode: mode,
                              generatedAt: generatedAt, isStale: isStale, now: date)
        } ?? "\(spokenProvider(provider, usage)), \(reason)")
    }
}

// MARK: - Provider Limits (every window of one provider)

/// One provider: its leading window as the value, the other windows as compact
/// rows. Lock Screen rectangular and Home Screen small.
struct ProviderLimitsWidgetLayout: View {
    let family: WidgetLayoutFamily
    let snapshot: UsageSnapshot?
    let provider: ProviderID
    let date: Date
    let settings: UsageSettings
    let isStale: Bool
    var isPaired = true

    /// As many compact rows as fit a small Home Screen widget under the value.
    static let maxRows = 3

    private var usage: ProviderUsage? { snapshot?.provider(provider) }
    private var cachedAt: Date? { WidgetText.cachedAt([usage], snapshot: snapshot, isStale: isStale) }
    private var isEnabled: Bool { settings.isEnabled(provider.rawValue) && usage?.status != ProviderUsage.accountHidden }
    private var allRows: [UsageWindow] { isEnabled ? WidgetText.windows(of: usage) : [] }
    private var headline: UsageWindow? { isEnabled ? WidgetText.headline(of: usage) : nil }
    private var others: [UsageWindow] { allRows.filter { $0.id != headline?.id } }
    private var mode: BarMode { settings.barMode }

    private var reason: String {
        guard isEnabled else { return WidgetText.turnedOff }
        return WidgetText.unavailable(snapshot: snapshot, usage: usage)
    }

    var body: some View {
        Group {
            switch family {
            case .small, .medium, .large: small
            case .accessoryRectangular, .accessoryCircular, .accessoryInline: rectangular
            }
        }
        .brandContext(.widget)
        .widgetDynamicTypeLimit()
    }

    // MARK: Lock Screen

    @ViewBuilder
    private var rectangular: some View {
        if !isPaired {
            Text(WidgetText.notPaired)
                .font(.system(size: 13))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            ViewThatFits(in: .vertical) {
                lockScreen(others: WidgetText.rows(others, count: 3, at: date))
                lockScreen(others: [])
            }
        }
    }

    private func lockScreen(others: [UsageWindow]) -> some View {
        AccessoryLimitRectangular(provider: provider, usage: usage, window: headline, others: others,
                                  mode: mode, date: date, generatedAt: cachedAt,
                                  isStale: cachedAt != nil, reason: reason, placeholder: isEnabled ? "N/A" : "Off")
    }

    // MARK: Home Screen

    @ViewBuilder
    private var small: some View {
        if !isPaired {
            WidgetNotPairedView()
        } else if let headline {
            // Rows give way, last first, until value and rows fit; "+N" says some were left out.
            let most = min(others.count, Self.maxRows)
            ViewThatFits(in: .vertical) {
                ForEach(0..<(most + 1), id: \.self) { fewer in
                    content(headline, rows: WidgetText.rows(others, count: most - fewer, at: date),
                            hidden: others.count - (most - fewer))
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                WidgetTitle(providerID: provider, name: WidgetText.providerName(provider, usage), usage: usage)
                Spacer(minLength: 4)
                WidgetValue(text: isEnabled ? "N/A" : "Off", suffix: nil)
                WidgetMetaLine(text: reason)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func content(_ headline: UsageWindow, rows: [UsageWindow], hidden: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetLeadBlock(id: provider, usage: usage, window: headline, mode: mode, date: date,
                            generatedAt: cachedAt, isStale: cachedAt != nil, hidden: hidden)
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(rows) { window in
                        WidgetWindowRow(window: window, mode: mode, date: date)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Usage Overview (medium)

/// The leading provider's value on the left, every other provider's overview
/// window (the headline one, or a higher one at 90% or more) as a compact row on the right.
struct OverviewWidgetLayout: View {
    let snapshot: UsageSnapshot?
    let date: Date
    let settings: UsageSettings
    let isStale: Bool
    var isPaired = true

    /// Provider rows that fit beside the value.
    static let maxRows = 5

    var body: some View {
        let accounts = WidgetText.visibleAccounts(snapshot: snapshot, settings: settings)
        let lead = WidgetText.leading(snapshot: snapshot, settings: settings, at: date)
        Group {
            if !isPaired {
                WidgetNotPairedView()
            } else if accounts.isEmpty {
                WidgetMessageView(text: WidgetText.noProviders(snapshot: snapshot, settings: settings))
            } else if let lead {
                // Other accounts; a lone one lists its other windows instead.
                let others = accounts.filter { $0.id != lead.account.id }
                ViewThatFits(in: .vertical) {
                    ForEach((0...Self.maxRows).reversed(), id: \.self) { limit in
                        layout(lead: lead, others: others, limit: limit)
                    }
                }
            } else {
                // Providers are signed in but report no limits.
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(accounts.prefix(Self.maxRows)) { account in
                        ProviderStatusRow(account: account, snapshot: snapshot)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .brandContext(.widget)
        .widgetDynamicTypeLimit()
    }

    private func layout(lead: (account: WidgetAccount, window: UsageWindow), others: [WidgetAccount], limit: Int) -> some View {
        let shown = WidgetText.accountRows(others, count: limit, at: date)
        let hidden = others.count - shown.count
        let windows = WidgetText.windows(of: lead.account.usage).filter { $0.id != lead.window.id }
        let leadCachedAt = WidgetText.cachedAt([lead.account.usage], snapshot: snapshot, isStale: isStale)
        return HStack(alignment: .top, spacing: 18) {
            WidgetLeadBlock(id: lead.account.provider, usage: lead.account.usage, window: lead.window, mode: settings.barMode,
                            date: date, generatedAt: leadCachedAt, isStale: leadCachedAt != nil, prominent: true,
                            showsCache: false)
                .frame(width: 132)
                .frame(maxHeight: .infinity, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 5) {
                if others.isEmpty {
                    // A lone account: its other windows.
                    ForEach(WidgetText.rows(windows, count: limit, at: date)) { window in
                        WidgetWindowRow(window: window, mode: settings.barMode, date: date)
                    }
                } else {
                    ForEach(shown) { account in
                        OverviewProviderRow(account: account, snapshot: snapshot, date: date, mode: settings.barMode)
                    }
                    WidgetMoreBadge(count: hidden, spelledOut: true)
                }
                Spacer(minLength: 0)
                if let line = WidgetText.cacheLine([lead.account] + others, snapshot: snapshot, isStale: isStale, now: date) {
                    WidgetMetaLine(text: line)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

/// One provider on one line: logo and name, its overview window's short name
/// and value: the headline window, or a higher one at 90% or more.
private struct OverviewProviderRow: View {
    let account: WidgetAccount
    let snapshot: UsageSnapshot?
    let date: Date
    let mode: BarMode

    var body: some View {
        let usage = account.usage
        let id = account.provider
        let window = WidgetText.overviewWindow(of: usage, at: date)
        HStack(spacing: 5) {
            WidgetProviderLogo(providerID: id.rawValue)
                .frame(width: 12, height: 12)
                .widgetInk()
                .accessibilityHidden(true)
            Text(account.shortName(11))
                .brandFont(.meta)
                .widgetInk()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 2)
            if let window {
                Text(WidgetText.tinyLabel(window))
                    .brandFont(.meta)
                    .widgetSecondary()
                    .lineLimit(1)
                Text(WidgetText.value(window, mode: mode, at: date))
                    .brandFont(.label)
                    .widgetInk()
                    .lineLimit(1)
                    .fixedSize()
                    .frame(minWidth: 38, alignment: .trailing)
            } else {
                Text(WidgetText.unavailable(snapshot: snapshot, usage: usage))
                    .brandFont(.meta)
                    .widgetSecondary()
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(window.map {
            "\(account.spokenName), \(WidgetText.windowName($0, providerID: id)), "
                + UsageGraphText.spokenValue(usedPercent: $0.reportedPercent(at: date), mode: mode)
        } ?? "\(account.spokenName), \(WidgetText.unavailable(snapshot: snapshot, usage: usage))")
    }
}

/// A provider that is signed in but reports no limits: its name and why.
private struct ProviderStatusRow: View {
    let account: WidgetAccount
    let snapshot: UsageSnapshot?

    var body: some View {
        HStack(spacing: 5) {
            WidgetProviderLogo(providerID: account.provider.rawValue)
                .frame(width: 12, height: 12)
                .widgetInk()
                .accessibilityHidden(true)
            Text(account.shortName(11))
                .brandFont(.meta)
                .widgetInk()
            Spacer(minLength: 4)
            Text(WidgetText.unavailable(snapshot: snapshot, usage: account.usage))
                .brandFont(.meta)
                .widgetSecondary()
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - All Limits (large)

/// The leading value on top, then every enabled provider and window with its
/// reset: a section per provider, or one line per provider once the sections
/// wouldn't fit.
struct AllLimitsWidgetLayout: View {
    let snapshot: UsageSnapshot?
    let date: Date
    let settings: UsageSettings
    let isStale: Bool
    var isPaired = true

    /// The extra-large portrait size: as wide as large, with room for every provider.
    var isTall = false

    /// Provider lines that fit in the large size in the one-line-per-provider mode.
    static let maxSummaryRows = 8
    /// The same in the extra-large size, without resets.
    static let maxTallRows = 18

    var body: some View {
        let accounts = WidgetText.visibleAccounts(snapshot: snapshot, settings: settings)
        let lead = WidgetText.leading(snapshot: snapshot, settings: settings, at: date)
        Group {
            if !isPaired {
                WidgetNotPairedView()
            } else if accounts.isEmpty {
                WidgetMessageView(text: WidgetText.noProviders(snapshot: snapshot, settings: settings))
            } else {
                // The first layout that fits wins: sections with a reset line per window, the
                // same tighter, one line per provider with resets, then without.
                ViewThatFits(in: .vertical) {
                    page(accounts, lead: lead, style: .sections(dense: false))
                    page(accounts, lead: lead, style: .sections(dense: true))
                    if isTall { page(accounts, lead: lead, style: .summary(resets: true, roomy: true)) }
                    page(accounts, lead: lead, style: .summary(resets: true))
                    page(accounts, lead: lead, style: .summary(resets: false))
                }
            }
        }
        .brandContext(.widget)
        .widgetDynamicTypeLimit()
    }

    private enum Style {
        case sections(dense: Bool)
        case summary(resets: Bool, roomy: Bool = false)
    }

    private func page(_ accounts: [WidgetAccount], lead: (account: WidgetAccount, window: UsageWindow)?, style: Style) -> some View {
        let shown: [WidgetAccount]
        switch style {
        case .sections: shown = accounts
        case .summary(resets: true, _) where isTall: shown = accounts
        case .summary: shown = WidgetText.accountRows(accounts, count: isTall ? Self.maxTallRows : Self.maxSummaryRows, at: date)
        }
        return VStack(alignment: .leading, spacing: 10) {
            if let lead {
                let cachedAt = WidgetText.cachedAt([lead.account.usage], snapshot: snapshot, isStale: isStale)
                WidgetLeadBlock(id: lead.account.provider, usage: lead.account.usage, window: lead.window, mode: settings.barMode,
                                date: date, generatedAt: cachedAt, isStale: cachedAt != nil,
                                prominent: true, showsCache: false, isLeading: true)
                    // Spare height goes under the list, not inside this block.
                    .fixedSize(horizontal: false, vertical: isTall)
            }
            VStack(alignment: .leading, spacing: sectionSpacing(style)) {
                ForEach(shown) { account in
                    switch style {
                    case .sections(let dense):
                        ProviderSection(account: account, snapshot: snapshot, date: date, mode: settings.barMode,
                                        dense: dense, isLeading: account.id == lead?.account.id)
                    case .summary(let resets, _):
                        ProviderSummaryRow(account: account, snapshot: snapshot, date: date, mode: settings.barMode,
                                           showsResets: resets, isLeading: account.id == lead?.account.id)
                    }
                }
                WidgetMoreBadge(count: accounts.count - shown.count, spelledOut: true)
            }
            Spacer(minLength: 0)
            footer(accounts)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func sectionSpacing(_ style: Style) -> CGFloat {
        switch style {
        case .sections(let dense): return dense ? 5 : isTall ? 14 : 8
        case .summary(let resets, let roomy): return roomy ? 14 : resets ? 5 : 6
        }
    }

    /// "Updated 10:41 · sample", or how old a cached reading is.
    @ViewBuilder
    private func footer(_ accounts: [WidgetAccount]) -> some View {
        if let snapshot {
            if let line = WidgetText.cacheLine(accounts, snapshot: snapshot, isStale: isStale, now: date) {
                WidgetMetaLine(text: line)
            } else {
                (Text("Updated ") + Text(snapshot.generatedAt, style: .time) + Text(snapshot.host.map { " · \($0)" } ?? ""))
                    .brandFont(.meta)
                    .widgetSecondary()
                    .lineLimit(1)
            }
        }
    }
}

/// A provider on one line: logo and name, then up to three windows side by
/// side, each with its short name and value and (room permitting) its reset.
/// The large widget's layout for many providers.
private struct ProviderSummaryRow: View {
    static let maxWindows = 3

    let account: WidgetAccount
    let snapshot: UsageSnapshot?
    let date: Date
    let mode: BarMode
    var showsResets = true
    var isLeading = false

    var body: some View {
        let usage = account.usage
        let id = account.provider
        let allWindows = WidgetText.windows(of: usage)
        let windows = WidgetText.rows(allWindows, count: Self.maxWindows, at: date)
        HStack(alignment: .top, spacing: 8) {
            HStack(spacing: 4) {
                WidgetProviderLogo(providerID: id.rawValue)
                    .frame(width: 12, height: 12)
                    .widgetInk()
                    .accessibilityHidden(true)
                // The short name: the plan line says "Go", "Plus", ...
                Text(account.shortName(allWindows.count > windows.count ? 8 : isLeading ? 10 : 11))
                    .brandFont(.meta)
                    .widgetInk()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    // Shrinks for width only: in a full widget SwiftUI would shrink every name for height.
                    .fixedSize(horizontal: false, vertical: true)
                if isLeading { WidgetAmberDot() }
                WidgetMoreBadge(count: allWindows.count - windows.count)
            }
            .frame(width: 92, alignment: .leading)

            if windows.isEmpty {
                Text(WidgetText.unavailable(snapshot: snapshot, usage: usage))
                    .brandFont(.meta)
                    .widgetSecondary()
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                // Empty cells keep the columns lined up from row to row.
                ForEach(0..<Self.maxWindows, id: \.self) { index in
                    if index < windows.count {
                        cell(windows[index])
                    } else {
                        Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                    }
                }
            }
        }
    }

    private func cell(_ window: UsageWindow) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text(WidgetText.tinyLabel(window))
                    .brandFont(.meta)
                    .widgetSecondary()
                    .minimumScaleFactor(0.8)
                Text(WidgetText.value(window, mode: mode, at: date))
                    .brandFont(.label)
                    .widgetInk()
                    .layoutPriority(1)
            }
            if showsResets {
                Text(WidgetText.countdown(window, at: date))
                    .brandFont(.meta)
                    .widgetSecondary()
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(account.spokenName), \(WidgetText.windowName(window, providerID: account.provider))")
        .accessibilityValue(UsageGraphText.spokenValue(usedPercent: window.reportedPercent(at: date), mode: mode))
    }
}

private struct ProviderSection: View {
    let account: WidgetAccount
    let snapshot: UsageSnapshot?
    let date: Date
    let mode: BarMode
    var dense = false
    var isLeading = false

    var body: some View {
        let usage = account.usage
        let windows = WidgetText.windows(of: usage)
        VStack(alignment: .leading, spacing: dense ? 1 : 3) {
            if let title = usage.accountTitle, let short = usage.shortAccount(14) {
                ViewThatFits(in: .horizontal) {
                    heading(title, plan: usage.planLabel)
                    heading(short, plan: usage.planLabel)
                    heading(short, plan: nil)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(account.spokenName)
            } else {
                heading(nil, plan: usage.planLabel)
            }
            if windows.isEmpty {
                Text(WidgetText.unavailable(snapshot: snapshot, usage: usage))
                    .brandFont(.meta)
                    .widgetSecondary()
                    .lineLimit(1)
            } else {
                ForEach(windows) { window in
                    LimitRow(window: window, mode: mode, date: date, dense: dense)
                }
            }
        }
    }
}

private extension ProviderSection {
    func heading(_ name: String?, plan: String?) -> some View {
        HStack(spacing: 5) {
            WidgetProviderLogo(providerID: account.provider.rawValue)
                .frame(width: 13, height: 13)
                .widgetInk()
                .accessibilityHidden(true)
            Text(WidgetText.providerName(account.provider, account.usage))
                .brandFont(.label)
                .widgetInk()
                .lineLimit(1)
            if let name {
                Text(name)
                    .brandFont(.meta)
                    .widgetInk()
                    .lineLimit(1)
            }
            if isLeading { WidgetAmberDot() }
            if let plan {
                Text(plan)
                    .brandFont(.meta)
                    .widgetSecondary()
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
        }
    }
}

/// One window of a provider section: its name, when it resets and its value.
private struct LimitRow: View {
    let window: UsageWindow
    let mode: BarMode
    let date: Date
    let dense: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            WidgetWindowLabel(window: window)
                .brandFont(.meta)
                .widgetSecondary()
            Spacer(minLength: 4)
            if window.resetsAt != nil {
                ViewThatFits(in: .horizontal) {
                    Text(dense ? WidgetText.countdown(window, at: date) : UsageFormat.resetText(window, now: date))
                    Text(WidgetText.countdown(window, at: date))
                }
                .brandFont(.meta)
                .widgetSecondary()
                .lineLimit(1)
            }
            Text(WidgetText.value(window, mode: mode, at: date))
                .brandFont(dense ? .meta : .label)
                .widgetInk()
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 38, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(WidgetText.windowName(window, providerID: nil))
        .accessibilityValue(UsageGraphText.spokenValue(usedPercent: window.reportedPercent(at: date), mode: mode))
    }
}

// MARK: - Sample data

/// Stand-in usage for widget placeholders and the gallery before the first fetch.
enum WidgetSampleData {
    static func snapshot(now: Date = .now) -> UsageSnapshot {
        func window(_ id: String, _ kind: String, _ label: String, _ percent: Double,
                    in seconds: TimeInterval?, length: Int?) -> UsageWindow {
            UsageWindow(id: id, kind: kind, label: label, percent: percent,
                        resetsAt: seconds.map { now.addingTimeInterval($0) }, windowSeconds: length)
        }
        return UsageSnapshot(
            generatedAt: now,
            host: "sample",
            companionVersion: "1.3.0",
            providers: [
                ProviderUsage(id: "claude", name: "Claude", plan: "max", account: nil, status: "ok",
                              error: nil, fetchedAt: now, windows: [
                                  window("five_hour", "session", "5-hour", 42, in: 2 * 3600 + 600, length: 18_000),
                                  window("weekly", "weekly", "Weekly", 18, in: 3 * 86_400 + 4 * 3600, length: 604_800),
                                  window("weekly_fable", "model", "Fable", 7, in: 3 * 86_400 + 4 * 3600, length: 604_800)
                              ]),
                ProviderUsage(id: "openai", name: "ChatGPT", plan: "plus", account: nil, status: "ok",
                              error: nil, fetchedAt: now, windows: [
                                  window("five_hour", "session", "5-hour", 12, in: 3600 + 1500, length: 18_000),
                                  window("weekly", "weekly", "Weekly", 45, in: 5 * 86_400, length: 604_800)
                              ]),
                ProviderUsage(id: "opencode", name: "OpenCode Go", plan: "go", account: nil, status: "ok",
                              error: nil, fetchedAt: now, windows: [
                                  window("five_hour", "session", "5-hour", 8, in: 4 * 3600, length: 18_000),
                                  window("weekly", "weekly", "Weekly", 22, in: 4 * 86_400 + 2 * 3600, length: 604_800),
                                  window("monthly", "monthly", "Monthly", 35, in: 18 * 86_400, length: 2_592_000)
                              ]),
                ProviderUsage(id: "openrouter", name: "OpenRouter", plan: "free", account: nil, status: "ok",
                              error: nil, fetchedAt: now, windows: [
                                  window("daily", "daily", "Free requests", 30, in: 9 * 3600, length: 86_400),
                                  window("key_limit", "credit", "Key credit limit", 64, in: nil, length: nil)
                              ]),
                ProviderUsage(id: "copilot", name: "Copilot", plan: "pro", account: nil, status: "ok",
                              error: nil, fetchedAt: now, windows: [
                                  window("monthly", "monthly", "Premium requests", 27, in: 12 * 86_400, length: 2_592_000)
                              ]),
                ProviderUsage(id: "gemini", name: "Gemini", plan: "free", account: nil, status: "ok",
                              error: nil, fetchedAt: now, windows: [
                                  window("daily", "daily", "Daily", 15, in: 7 * 3600, length: 86_400),
                                  window("daily_gemini-2.5-pro", "model", "Gemini 2.5 Pro", 52, in: 7 * 3600, length: 86_400),
                                  window("daily_gemini-2.5-flash", "model", "Gemini 2.5 Flash", 9, in: 7 * 3600, length: 86_400),
                                  window("daily_gemini-2.5-flash-lite", "model", "Gemini 2.5 Flash-Lite", 3, in: 7 * 3600, length: 86_400)
                              ]),
                ProviderUsage(id: "cursor", name: "Cursor", plan: "pro", account: nil, status: "ok",
                              error: nil, fetchedAt: now, windows: [
                                  window("monthly", "monthly", "Included requests", 61, in: 20 * 86_400, length: 2_592_000)
                              ]),
                ProviderUsage(id: "zai", name: "Z.ai", plan: "lite", account: nil, status: "ok",
                              error: nil, fetchedAt: now, windows: [
                                  window("five_hour", "session", "5-hour", 33, in: 3 * 3600, length: 18_000),
                                  window("monthly", "monthly", "Monthly", 11, in: 25 * 86_400, length: 2_592_000)
                              ])
            ]
        )
    }
}
