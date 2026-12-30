import AppIntents
import WidgetKit

/// Reads the payload the Watch app saved in the App Group and lays out entries that tick the
/// countdown down and flip to "Reset" on time. There is no network call: the iPhone pushes
/// new data to the Watch app, which reloads the timelines.
struct WatchLimitProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> WatchLimitEntry {
        .example()
    }

    func snapshot(for configuration: WatchLimitIntent, in context: Context) async -> WatchLimitEntry {
        let store = WatchUsageStore()
        let usage = store.load()
        if context.isPreview, usage == nil { return .example(configuration.choice) }
        return WatchLimitEntry(date: .now, usage: usage, choice: configuration.choice,
                               enabledProviderIDs: store.widgetProviderIDs)
    }

    func timeline(for configuration: WatchLimitIntent, in context: Context) async -> Timeline<WatchLimitEntry> {
        let store = WatchUsageStore()
        let usage = store.load()
        let enabledProviderIDs = store.widgetProviderIDs
        let entries = WatchComplication.entryDates(for: usage, from: .now).map {
            WatchLimitEntry(date: $0, usage: usage, choice: configuration.choice,
                            enabledProviderIDs: enabledProviderIDs)
        }
        return Timeline(entries: entries, policy: .atEnd)
    }

    /// What the watch face gallery offers: the default, and the two most common providers.
    func recommendations() -> [AppIntentRecommendation<WatchLimitIntent>] {
        var items = [AppIntentRecommendation(intent: WatchLimitIntent(), description: "Most used limit")]
        let choices = WatchProviderOptions.choices(for: WatchUsageStore().widgetProviderIDs)
        for provider in choices.dropFirst().prefix(2) {
            guard let name = provider.providerID?.displayName else { continue }
            let intent = WatchLimitIntent()
            intent.provider = provider
            items.append(AppIntentRecommendation(intent: intent, description: name))
        }
        return items
    }
}
