import SwiftUI
import WidgetKit

@main
struct MeterkatWidgetBundle: WidgetBundle {
    init() { Brand.registerFonts() }

    var body: some Widget {
        UsageSingleWidget()
        ProviderLimitsWidget()
        UsageOverviewWidget()
        UsageLargeWidget()
    }
}

/// The Mac has no Lock Screen, so it gets the system sizes only.
enum WidgetFamilies {
    static var singleLimit: [WidgetFamily] {
        #if os(macOS)
        [.systemSmall]
        #else
        [.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline]
        #endif
    }

    static var providerLimits: [WidgetFamily] {
        #if os(macOS)
        [.systemSmall]
        #else
        [.accessoryRectangular, .systemSmall]
        #endif
    }

    static var allLimits: [WidgetFamily] {
        if #available(iOS 27, macOS 27, *) { return [.systemLarge, .systemExtraLargePortrait] }
        return [.systemLarge]
    }
}

struct UsageSingleWidget: Widget {
    let kind = "UsageSingleWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: UsageLimitIntent.self, provider: SingleLimitProvider()) { entry in
            SingleLimitView(entry: entry)
        }
        .configurationDisplayName("Usage Limit")
        .description("One usage limit of any provider, with its reset time.")
        .supportedFamilies(WidgetFamilies.singleLimit)
    }
}

struct ProviderLimitsWidget: Widget {
    let kind = "ProviderLimitsWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: ProviderLimitsIntent.self, provider: ProviderLimitsProvider()) { entry in
            ProviderLimitsView(entry: entry)
        }
        .configurationDisplayName("Provider Limits")
        .description("One provider's leading limit, with its other windows beside it.")
        .supportedFamilies(WidgetFamilies.providerLimits)
    }
}

struct UsageOverviewWidget: Widget {
    let kind = "UsageOverviewWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: UsageTimelineProvider()) { entry in
            OverviewView(entry: entry)
        }
        .configurationDisplayName("Usage Overview")
        .description("Your most-used limit, with every other provider's beside it.")
        .supportedFamilies([.systemMedium])
    }
}

struct UsageLargeWidget: Widget {
    let kind = "UsageLargeWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: UsageTimelineProvider()) { entry in
            LargeUsageView(entry: entry)
        }
        .configurationDisplayName("All Limits")
        .description("Every provider and limit with reset times.")
        .supportedFamilies(WidgetFamilies.allLimits)
    }
}
