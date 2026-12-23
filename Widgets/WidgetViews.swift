import SwiftUI
import WidgetKit

// Entry views: each maps the widget family and timeline entry onto a layout
// from Shared/WidgetLayouts.swift, which the app's widget gallery also renders.

private let openURL = URL(string: "meterkat://open")

extension WidgetLayoutFamily {
    init(_ family: WidgetFamily) {
        switch family {
        case .systemSmall: self = .small
        case .systemMedium: self = .medium
        case .accessoryRectangular: self = .accessoryRectangular
        case .accessoryCircular: self = .accessoryCircular
        case .accessoryInline: self = .accessoryInline
        // systemLarge, and systemExtraLargePortrait, which is the same width and only taller.
        default: self = .large
        }
    }
}

extension View {
    /// The brand ground (white, or #111111 in dark) on the Home Screen and the
    /// desktop in full-colour mode. The Lock Screen draws its own (vibrant)
    /// backdrop, and the accented and tinted modes replace the ground with the
    /// system's, so those stay clear.
    func usageWidgetBackground(_ family: WidgetLayoutFamily) -> some View {
        modifier(UsageWidgetGround(family: family))
    }
}

private struct UsageWidgetGround: ViewModifier {
    let family: WidgetLayoutFamily
    @Environment(\.widgetRenderingMode) private var renderingMode

    func body(content: Content) -> some View {
        content.containerBackground(for: .widget) {
            if family.isAccessory || renderingMode != .fullColor {
                Color.clear
            } else {
                Brand.ground
            }
        }
    }
}

struct SingleLimitView: View {
    @Environment(\.widgetFamily) private var widgetFamily
    let entry: UsageEntry

    var body: some View {
        let family = WidgetLayoutFamily(widgetFamily)
        SingleLimitWidgetLayout(family: family, snapshot: entry.snapshot, provider: entry.provider,
                                slot: entry.slot, date: entry.date, settings: entry.settings,
                                isStale: entry.isStale, isPaired: entry.isPaired)
            .usageWidgetBackground(family)
            .widgetURL(entry.snapshot?.provider(entry.provider)?.appURL ?? openURL)
    }
}

struct ProviderLimitsView: View {
    @Environment(\.widgetFamily) private var widgetFamily
    let entry: UsageEntry

    var body: some View {
        let family = WidgetLayoutFamily(widgetFamily)
        ProviderLimitsWidgetLayout(family: family, snapshot: entry.snapshot, provider: entry.provider,
                                   date: entry.date, settings: entry.settings,
                                   isStale: entry.isStale, isPaired: entry.isPaired)
            .usageWidgetBackground(family)
            .widgetURL(entry.snapshot?.provider(entry.provider)?.appURL ?? openURL)
    }
}

struct OverviewView: View {
    let entry: UsageEntry

    var body: some View {
        OverviewWidgetLayout(snapshot: entry.snapshot, date: entry.date, settings: entry.settings,
                             isStale: entry.isStale, isPaired: entry.isPaired)
            .usageWidgetBackground(.medium)
            .widgetURL(openURL)
    }
}

struct LargeUsageView: View {
    @Environment(\.widgetFamily) private var widgetFamily
    let entry: UsageEntry

    var body: some View {
        AllLimitsWidgetLayout(snapshot: entry.snapshot, date: entry.date, settings: entry.settings,
                              isStale: entry.isStale, isPaired: entry.isPaired, isTall: widgetFamily != .systemLarge)
            .usageWidgetBackground(.large)
            .widgetURL(openURL)
    }
}
