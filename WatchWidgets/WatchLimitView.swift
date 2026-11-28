import SwiftUI
import WidgetKit

/// The complication for each watch face family. Colors come from the same thresholds as the
/// iPhone's rings (green below 60%, orange below 85%, red above), and every gauge or bar is
/// `widgetAccentable`, so in accented and vibrant faces the system recolors it with the face.
struct WatchLimitView: View {
    @Environment(\.widgetFamily) private var family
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
        // Old numbers are dimmed rather than shown as current.
        .opacity(entry.isStale ? 0.6 : 1)
        .containerBackground(for: .widget) { Color.clear }
    }
}

private func gaugeTint(_ limit: WatchLimit, at date: Date) -> Color {
    UsageFormat.tint(for: limit.window.effectivePercent(at: date))
}

private func percentValue(_ limit: WatchLimit, at date: Date) -> Double {
    limit.window.effectivePercent(at: date)
}

// MARK: - Circular

/// A ring for one limit with its percentage and the time to its reset.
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
                    Text(UsageFormat.percent(value))
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text(WatchComplication.countdown(limit.window, at: date))
                        .font(.system(size: 9, weight: .medium))
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .tint(gaugeTint(limit, at: date))
            .widgetAccentable()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(WatchComplication.spokenSummary(limit, at: date))
        } else if entry.usage != nil {
            // Synced, but the chosen provider reported no limit.
            Gauge(value: 0, in: 0...100) {
                Text("N/A")
            } currentValueLabel: {
                Text("N/A")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .accessibilityLabel(WatchComplication.inlineVariants(limit: nil, choice: entry.choice, isSample: false, at: entry.date)[0])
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

/// The percentage in the corner and a curved gauge along the edge, labelled with the limit
/// and the time to its reset.
struct WatchCornerView: View {
    let entry: WatchLimitEntry

    var body: some View {
        if let limit = entry.limit {
            let date = entry.date
            let value = percentValue(limit, at: date)
            Text(UsageFormat.percent(value))
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.6)
                .widgetAccentable()
                .widgetLabel {
                    Gauge(value: value, in: 0...100) {
                        Text(limit.shortName)
                    } currentValueLabel: {
                        Text(UsageFormat.percent(value))
                    } minimumValueLabel: {
                        Text(entry.isSample ? "Demo" : WidgetText.tinyLabel(limit.window))
                    } maximumValueLabel: {
                        Text(WatchComplication.countdown(limit.window, at: date))
                    }
                    .tint(gaugeTint(limit, at: date))
                }
                .accessibilityLabel(WatchComplication.spokenSummary(limit, at: date))
        } else {
            let text = WatchComplication.inlineVariants(limit: nil, choice: entry.choice, isSample: false, at: entry.date)[0]
            Image(systemName: entry.usage == nil ? "iphone" : "minus")
                .font(.system(size: 20))
                .widgetLabel(text)
        }
    }
}

// MARK: - Rectangular

/// One provider's limits as bars with short labels (5h, Week), under its logo and the time
/// to the soonest reset.
struct WatchRectangularView: View {
    /// Four bars and the header fit; more get a "+N".
    private static let maxRows = 4

    let entry: WatchLimitEntry

    var body: some View {
        if let limit = entry.limit {
            let date = entry.date
            let all = WidgetText.windows(of: limit.provider)
            let rows = Array(all.prefix(Self.maxRows))
            let fontSize: CGFloat = rows.count >= 4 ? 10 : 11
            VStack(alignment: .leading, spacing: rows.count >= 4 ? 1 : 3) {
                header(limit, rows: rows, hidden: all.count - rows.count, fontSize: fontSize, date: date)
                ForEach(rows) { window in
                    row(window, fontSize: fontSize, date: date)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("Meterkat")
                    .font(.headline)
                    .widgetAccentable()
                Text(entry.choice.provider.map { "\($0.displayName): no data" } ?? WatchComplication.notSynced)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func header(_ limit: WatchLimit, rows: [UsageWindow], hidden: Int, fontSize: CGFloat,
                        date: Date) -> some View {
        let next = rows
            .filter { ($0.resetsAt ?? .distantPast) > date }
            .min { ($0.resetsAt ?? .distantFuture) < ($1.resetsAt ?? .distantFuture) }
        return HStack(spacing: 4) {
            ProviderLogo(providerID: limit.provider.id)
                .frame(width: 12, height: 12)
                .accessibilityHidden(true)
            Text(limit.shortName)
                .fontWeight(.semibold)
                .lineLimit(1)
            if entry.isSample {
                Label("Sample", systemImage: "testtube.2")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(.secondary)
            } else if let next {
                // The soonest reset among the rows.
                Label(WidgetText.countdown(next, at: date), systemImage: "arrow.clockwise")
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

    private func row(_ window: UsageWindow, fontSize: CGFloat, date: Date) -> some View {
        let used = window.effectivePercent(at: date)
        return HStack(spacing: 5) {
            Text(WidgetText.shortLabel(window))
                .font(.system(size: fontSize, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 36, alignment: .leading)
            PaceBar(window: window, mode: .used, tint: UsageFormat.tint(for: used), at: date, height: 5, style: .thin)
                .frame(minWidth: 30)
                .widgetAccentable()
            Text(UsageFormat.percent(used))
                .font(.system(size: fontSize, weight: .medium, design: .monospaced))
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 32, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(window.label)
        .accessibilityValue("\(UsageFormat.percent(used)) used")
    }
}

// MARK: - Inline

/// "Claude 32% · 2h 14m": text only, the longest variant that fits.
struct WatchInlineView: View {
    let entry: WatchLimitEntry

    var body: some View {
        let variants = WatchComplication.inlineVariants(limit: entry.limit, choice: entry.choice,
                                                        isSample: entry.isSample, at: entry.date)
        ViewThatFits {
            Text(variants[0])
            Text(variants[min(1, variants.count - 1)])
            Text(variants[variants.count - 1])
        }
        .widgetAccentable()
    }
}
