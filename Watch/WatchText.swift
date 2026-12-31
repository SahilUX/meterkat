import Foundation

// The words on the Watch app's screens, as plain functions so SharedTests can
// pin them. The Watch app compiles only part of Shared, so this file can't use
// `WidgetText`.

enum WatchText {
    /// "Open Meterkat on iPhone": the empty state, and the status when nothing has synced.
    static let openOnPhone = "Open Meterkat on iPhone"
    static let sampleData = "Sample data"
    static let emptyDetail = "Usage appears after your iPhone syncs."

    /// A reading older than this is called out as old.
    static let staleAfter: TimeInterval = 3 * 3600

    /// The status row: "Sample data", or when the iPhone last sent usage.
    static func status(updatedAt: Date, isSample: Bool, now: Date) -> String {
        if isSample { return sampleData }
        let age = max(0, now.timeIntervalSince(updatedAt))
        let minutes = SafeNumber.seconds(age) / 60
        if minutes < 1 { return "Synced just now" }
        if minutes < 60 { return "Synced \(minutes) min ago" }
        let hours = minutes / 60
        if hours < 24 { return "Synced \(hours) hr ago" }
        return "Synced \(hours / 24) d ago"
    }

    /// "42%": a window's value, over 100 as reported (see `shownPercent` for the limits).
    static func value(_ window: WatchWindow, now: Date) -> String {
        "\(Int(percent(window, now: now).rounded()))%"
    }

    /// The window's percentage, 0 once its reset time has passed.
    static func percent(_ window: WatchWindow, now: Date) -> Double {
        if let reset = window.resetsAt, hasPassed(reset, now: now) { return 0 }
        return window.shownPercent
    }

    /// Compares seconds, not dates: whether a date that isn't a number is `<=` another
    /// depends on the system version.
    private static func hasPassed(_ reset: Date, now: Date) -> Bool {
        reset.timeIntervalSince(now) <= 0
    }

    /// "2h 14m", "3d 4h", "12m".
    static func countdown(to date: Date, from now: Date) -> String {
        let seconds = max(0, SafeNumber.seconds(date.timeIntervalSince(now)))
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3_600
        let minutes = (seconds % 3_600) / 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(minutes)m" }
        return "\(max(minutes, 1))m"
    }

    /// "Resets in 2h 14m", "Reset" once it has, "No reset time" when the window has none.
    static func resetLine(_ window: WatchWindow, now: Date) -> String {
        guard let reset = window.resetsAt else { return "No reset time" }
        if hasPassed(reset, now: now) { return "Reset" }
        return "Resets in \(countdown(to: reset, from: now))"
    }

    /// "5h", "Week", "Fable": the short name in a compact row. The payload carries
    /// the window's id and label; a per-model window uses its own label.
    static func shortLabel(_ window: WatchWindow) -> String {
        switch window.id {
        case "five_hour": return "5h"
        case "weekly": return "Week"
        case "monthly": return "Month"
        case "daily": return "Day"
        case "key_limit": return "Key limit"
        default: return window.label
        }
    }

    /// The window's own name for a heading: "5-hour limit", "Weekly limit", "Fable weekly".
    static func windowName(_ window: WatchWindow) -> String {
        switch window.id {
        case "five_hour": return "5-hour limit"
        case "weekly": return "Weekly limit"
        case "monthly": return "Monthly limit"
        case "daily": return "Daily limit"
        case "key_limit": return "Key credit limit"
        default:
            let modelPeriods = [("weekly_", "weekly"), ("monthly_", "monthly"), ("daily_", "daily")]
            for (prefix, word) in modelPeriods where window.id.hasPrefix(prefix) {
                return "\(window.label) \(word)"
            }
            return window.label
        }
    }

    /// "Claude, 5-hour limit, 42 percent used, resets in 2 hours 14 minutes".
    static func spokenSummary(provider: WatchProvider, window: WatchWindow, now: Date) -> String {
        var parts = [provider.name] + [provider.account].compactMap { $0 }
        parts += [windowName(window).lowercasedFirst,
                  "\(Int(percent(window, now: now).rounded())) percent used"]
        if let reset = window.resetsAt {
            parts.append(hasPassed(reset, now: now) ? "has reset" : "resets in \(spokenDuration(reset.timeIntervalSince(now)))")
        }
        return parts.joined(separator: ", ")
    }

    /// "3 days", "2 hours 14 minutes", "12 minutes".
    static func spokenDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, SafeNumber.seconds(seconds))
        let days = total / 86_400
        let hours = (total % 86_400) / 3_600
        let minutes = (total % 3_600) / 60
        func unit(_ count: Int, _ word: String) -> String { "\(count) \(word)\(count == 1 ? "" : "s")" }
        if days >= 2 { return unit(days, "day") }
        if days == 1 { return hours > 0 ? "1 day \(unit(hours, "hour"))" : "1 day" }
        if hours > 0 { return minutes > 0 ? "\(unit(hours, "hour")) \(unit(minutes, "minute"))" : unit(hours, "hour") }
        return unit(max(minutes, 1), "minute")
    }
}

private extension String {
    /// "Weekly limit" → "weekly limit"; a model's name ("Fable weekly") keeps its case.
    var lowercasedFirst: String {
        guard let first = split(separator: " ").first,
              ["Weekly", "Monthly", "Daily", "5-hour", "Key"].contains(String(first)) else { return self }
        return prefix(1).lowercased() + dropFirst()
    }
}
