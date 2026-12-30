import SwiftUI
import WidgetKit

/// The complication for each watch face family. Complications keep the
/// system font and the face's own tint: gauges and values are
/// `widgetAccentable`, so accented and vibrant faces recolour them, and
/// nothing depends on colour. No bars: a native gauge or a labelled value.
struct WatchLimitView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    let entry: WatchLimitEntry

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular: WatchCircularView(entry: entry)
            case .accessoryCorner: WatchCornerView(entry: entry)
            case .accessoryRectangular: WatchRectangularView(entry: entry)
            case .accessoryInline: WatchInlineView(entry: entry)
            default: Text("Meterkat")
            }
        }
        // Old numbers are dimmed rather than shown as current. Always-on is dimmed already.
        .opacity(entry.isStale && !isLuminanceReduced ? 0.6 : 1)
        .containerBackground(for: .widget) { Color.clear }
    }
}

/// Capped at 100 for gauges. Text shows `reportedPercent`, which isn't capped.
private func percentValue(_ limit: WatchLimit, at date: Date) -> Double {
    limit.window.effectivePercent(at: date)
}

// MARK: - Circular

/// A gauge for one limit with its value and the limit's short name.
struct WatchCircularView: View {
    let entry: WatchLimitEntry

    var body: some View {
        if let limit = entry.limit {
            let date = entry.date
            let value = percentValue(limit, at: date)
            Gauge(value: value, in: 0...100) {
                Text(WidgetText.tinyLabel(limit.window))
            } currentValueLabel: {
                VStack(spacing: 0) {
                    if entry.isSample {
                        Image(systemName: "testtube.2")
                            .font(.system(size: 7, weight: .bold))
                    }
                    // The gauge stops at 100; the number shows over-limit usage as it is.
                    Text(UsageFormat.percent(limit.window.reportedPercent(at: date)))
                        .font(.system(size: 15, weight: .semibold))
                        .monospacedDigit()
                    Text(WidgetText.tinyLabel(limit.window))
                        .font(.system(size: 9, weight: .medium))
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .widgetAccentable()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(WatchComplication.spokenSummary(limit, at: date))
        } else if entry.usage != nil || entry.disabledProviderLabel != nil {
            // Synced, but the chosen provider reported no limit.
            Gauge(value: 0, in: 0...100) {
                Text(entry.disabledProviderLabel == nil ? "N/A" : "Off")
            } currentValueLabel: {
                Text(entry.disabledProviderLabel == nil ? "N/A" : "Off")
                    .font(.system(size: 13, weight: .semibold))
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .accessibilityLabel(entry.disabledProviderLabel ?? WatchComplication.inlineVariants(limit: nil, choice: entry.choice, isSample: false, at: entry.date)[0])
        } else {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "iphone")
                    .font(.system(size: 18))
            }
            .accessibilityLabel(WatchComplication.notSynced)
        }
    }
}

// MARK: - Corner

/// The value in the corner and a curved gauge along the edge, labelled with the limit
/// and the time to its reset.
struct WatchCornerView: View {
    let entry: WatchLimitEntry

    var body: some View {
        if let limit = entry.limit {
            let date = entry.date
            let value = percentValue(limit, at: date)
            cornerValue(limit, value: value, date: date)
                .accessibilityLabel(WatchComplication.spokenSummary(limit, at: date))
        } else {
            let text = entry.disabledProviderLabel ?? WatchComplication.inlineVariants(limit: nil, choice: entry.choice, isSample: false, at: entry.date)[0]
            Image(systemName: entry.usage == nil ? "iphone" : "minus")
                .font(.system(size: 20))
                .cornerLabel(text)
        }
    }

    @ViewBuilder
    private func cornerValue(_ limit: WatchLimit, value: Double, date: Date) -> some View {
        // `value` is capped for the gauge; the text shows over-limit usage as it is.
        let shown = UsageFormat.percent(limit.window.reportedPercent(at: date))
        let text = Text(shown)
            .font(.system(size: 20, weight: .semibold))
            .monospacedDigit()
            .minimumScaleFactor(0.6)
            .widgetAccentable()
        #if os(macOS)
        // The proofs only: the curved label is the watch face's to draw.
        text
        #else
        text.widgetLabel {
            Gauge(value: value, in: 0...100) {
                Text(limit.shortName)
            } currentValueLabel: {
                Text(shown)
            } minimumValueLabel: {
                Text(entry.isSample ? "Demo" : WidgetText.tinyLabel(limit.window))
            } maximumValueLabel: {
                Text(WatchComplication.countdown(limit.window, at: date))
            }
        }
        #endif
    }
}

private extension View {
    @ViewBuilder
    func cornerLabel(_ text: String) -> some View {
        #if os(macOS)
        self
        #else
        widgetLabel(text)
        #endif
    }
}

// MARK: - Rectangular

/// One provider's limits as labelled values: its logo and name over a line each for up to
/// four windows with the short name, the reset and the value. No bars.
struct WatchRectangularView: View {
    /// Four lines and the header fit; more get a "+N".
    private static let maxRows = 4

    let entry: WatchLimitEntry

    var body: some View {
        if let limit = entry.limit {
            let date = entry.date
            let all = WidgetText.windows(of: limit.provider)
            let rows = Array(all.prefix(Self.maxRows))
            let fontSize: CGFloat = rows.count >= 4 ? 11 : 12
            VStack(alignment: .leading, spacing: rows.count >= 4 ? 0 : 2) {
                header(limit, hidden: all.count - rows.count, fontSize: fontSize)
                ForEach(rows) { window in
                    row(window, limit: limit, fontSize: fontSize, date: date)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("Meterkat")
                    .font(.headline)
                    .widgetAccentable()
                Text(entry.disabledProviderLabel ?? entry.choice.provider.map { "\($0.displayName): no data" } ?? WatchComplication.notSynced)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func header(_ limit: WatchLimit, hidden: Int, fontSize: CGFloat) -> some View {
        HStack(spacing: 4) {
            WidgetProviderLogo(providerID: limit.provider.id)
                .frame(width: 12, height: 12)
                .accessibilityHidden(true)
            Text(limit.shortName)
                .fontWeight(.semibold)
                .lineLimit(1)
            if entry.isSample {
                Label("Sample", systemImage: "testtube.2")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            WidgetMoreBadge(count: hidden, fontSize: fontSize)
        }
        .font(.system(size: fontSize, weight: .medium))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .widgetAccentable()
    }

    private func row(_ window: UsageWindow, limit: WatchLimit, fontSize: CGFloat, date: Date) -> some View {
        let used = window.reportedPercent(at: date)
        let title = WidgetText.windowName(window, providerID: limit.provider.providerID)
        return HStack(spacing: 5) {
            Text(WidgetText.shortLabel(window))
                .font(.system(size: fontSize, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 38, alignment: .leading)
            Text(WatchComplication.countdown(window, at: date))
                .font(.system(size: fontSize))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 2)
            Text(UsageFormat.percent(used))
                .font(.system(size: fontSize, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .widgetAccentable()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(limit.shortName), \(title)")
        .accessibilityValue(UsageGraphText.spokenValue(usedPercent: used, mode: .used)
                            + (window.resetsAt.map { ", " + resetSpoken($0, date) } ?? ""))
    }

    private func resetSpoken(_ reset: Date, _ now: Date) -> String {
        reset <= now ? "has reset" : "resets in \(UsageGraphText.spokenDuration(reset.timeIntervalSince(now)))"
    }
}

// MARK: - Inline

/// "Claude 32% · 2h 14m": text only, the longest variant that fits.
struct WatchInlineView: View {
    let entry: WatchLimitEntry

    var body: some View {
        let variants = entry.disabledProviderLabel.map { [$0, "Off"] } ?? WatchComplication.inlineVariants(limit: entry.limit, choice: entry.choice,
                                                        isSample: entry.isSample, at: entry.date)
        ViewThatFits {
            Text(variants[0])
            Text(variants[min(1, variants.count - 1)])
            Text(variants[variants.count - 1])
        }
        .widgetAccentable()
        .accessibilityLabel(entry.limit.map { WatchComplication.spokenSummary($0, at: entry.date) } ?? variants[0])
    }
}
