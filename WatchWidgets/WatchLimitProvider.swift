import AppIntents
import WidgetKit

struct WatchLimitEntry: TimelineEntry {
    var date: Date
    /// What the Watch app last received, or nil before the first sync and after the demo ends.
    var usage: WatchUsage?
    var choice: WatchLimitChoice

    private var snapshot: UsageSnapshot? { usage?.snapshot }

    /// The limit to draw at `date`; the most-used one moves on when a window resets.
    var limit: WatchLimit? {
        snapshot.flatMap { WatchComplication.resolve(choice, in: $0, at: date) }
    }

    var isSample: Bool { usage?.isSample == true }
    var isStale: Bool { usage.map { WatchComplication.isStale($0, at: date) } ?? false }

    /// The Smart Stack surfaces a limit that is close to its cap.
    var relevance: TimelineEntryRelevance? {
        guard let limit else { return nil }
        let score = WatchComplication.relevanceScore(percent: limit.window.effectivePercent(at: date), isStale: isStale)
        return TimelineEntryRelevance(score: score, duration: WatchComplication.tick)
    }

    /// Example data for the placeholder and the complication gallery.
    static func example(_ choice: WatchLimitChoice = .mostUsed) -> WatchLimitEntry {
        WatchLimitEntry(date: .now, usage: WatchUsage(snapshot: WidgetSampleData.snapshot()), choice: choice)
    }
}

/// Reads the payload the Watch app saved in the App Group and lays out entries that tick the
/// countdown down and flip to "Reset" on time. There is no network call: the iPhone pushes
/// new data to the Watch app, which reloads the timelines.
struct WatchLimitProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> WatchLimitEntry {
        .example()
    }

    func snapshot(for configuration: WatchLimitIntent, in context: Context) async -> WatchLimitEntry {
        let usage = WatchUsageStore().load()
        if context.isPreview, usage == nil { return .example(configuration.choice) }
        return WatchLimitEntry(date: .now, usage: usage, choice: configuration.choice)
    }

    func timeline(for configuration: WatchLimitIntent, in context: Context) async -> Timeline<WatchLimitEntry> {
        let usage = WatchUsageStore().load()
        let entries = WatchComplication.entryDates(for: usage, from: .now).map {
            WatchLimitEntry(date: $0, usage: usage, choice: configuration.choice)
        }
        return Timeline(entries: entries, policy: .atEnd)
    }

    /// What the watch face gallery offers: the default, and the two most common providers.
    func recommendations() -> [AppIntentRecommendation<WatchLimitIntent>] {
        var items = [AppIntentRecommendation(intent: WatchLimitIntent(), description: "Most used limit")]
        for (provider, name) in [(WatchProviderChoice.claude, "Claude"), (.openai, "OpenAI")] {
            let intent = WatchLimitIntent()
            intent.provider = provider
            items.append(AppIntentRecommendation(intent: intent, description: name))
        }
        return items
    }
}
