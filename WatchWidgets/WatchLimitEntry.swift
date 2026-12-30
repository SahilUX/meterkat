import WidgetKit

struct WatchLimitEntry: TimelineEntry {
    var date: Date
    /// What the Watch app last received, or nil before the first sync and after the demo ends.
    var usage: WatchUsage?
    var choice: WatchLimitChoice
    var enabledProviderIDs: [String]? = nil

    private var snapshot: UsageSnapshot? {
        guard var snapshot = usage?.snapshot else { return nil }
        if let enabledProviderIDs {
            snapshot.providers.removeAll { !enabledProviderIDs.contains($0.id) }
        }
        return snapshot
    }

    var disabledProviderLabel: String? {
        guard let provider = choice.provider,
              enabledProviderIDs?.contains(provider.rawValue) == false else { return nil }
        return "\(provider.displayName): off"
    }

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
