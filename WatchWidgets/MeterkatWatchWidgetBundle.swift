import SwiftUI
import WidgetKit

@main
struct MeterkatWatchWidgetBundle: WidgetBundle {
    init() { Brand.registerFonts() }

    var body: some Widget {
        WatchLimitWidget()
    }
}

/// One configurable complication for every watch face slot: pick a provider and a limit,
/// or leave both on "Most used".
struct WatchLimitWidget: Widget {
    let kind = "WatchLimitWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: WatchLimitIntent.self, provider: WatchLimitProvider()) { entry in
            WatchLimitView(entry: entry)
        }
        .configurationDisplayName("Usage Limit")
        .description("One limit as a gauge with its reset countdown. The rectangular size shows all of the provider's limits.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}
