import Foundation

/// The words around a usage graph: its spoken summary, the reset line under
/// it and the legend. Pure, so `SharedTests` can pin them.
enum UsageGraphText {
    /// The legend, shown once per screen rather than under every graph.
    static let legend = "Solid: so far · Dashed: forecast · Dotted: even pace"
    static let noHistory = "Not enough history yet"
    #if os(iOS)
    static let resetPassed = "This window has reset. Pull to refresh."
    #else
    // No pull gesture outside iOS.
    static let resetPassed = "This window has reset. Refresh to see the new one."
    #endif

    static func timeShare(elapsed: Double, length: Double, mode: BarMode) -> String? {
        guard elapsed.isFinite, length.isFinite, length > 0 else { return nil }
        let fraction = min(max(elapsed / length, 0), 1)
        let unit: String
        switch length {
        case 18_000: unit = "5 hours"
        case 86_400: unit = "day"
        case 604_800: unit = "week"
        case (28 * 86_400)...(31 * 86_400): unit = "month"
        default: unit = "window"
        }
        let percent = mode == .used ? fraction * 100 : (1 - fraction) * 100
        return "\(UsageFormat.percent(percent)) of \(unit) \(mode == .used ? "passed" : "left")"
    }

    /// What VoiceOver reads for one graph, e.g. "Claude, weekly limit,
    /// 68 percent used, resets in 3 days, updated 10 minutes ago".
    /// `usedPercent` is the raw value, which may be over 100.
    static func spokenSummary(provider: String?, window: String, usedPercent: Double, mode: BarMode,
                              resetsAt: Date?, updatedAt: Date?, isCached: Bool = false, now: Date) -> String {
        var parts: [String] = []
        if let provider, !provider.isEmpty { parts.append(provider) }
        parts.append(spokenWindowName(window))
        parts.append(spokenValue(usedPercent: usedPercent, mode: mode))
        if let resetsAt {
            parts.append(resetsAt <= now ? "has reset" : "resets in \(spokenDuration(resetsAt.timeIntervalSince(now)))")
        }
        if let updatedAt {
            let age = now.timeIntervalSince(updatedAt)
            let verb = isCached ? "cached" : "updated"
            parts.append(age < 60 ? "\(verb) just now" : "\(verb) \(spokenDuration(age)) ago")
        }
        return parts.joined(separator: ", ")
    }

    /// "68 percent used", "32 percent remaining", "112 percent used".
    static func spokenValue(usedPercent: Double, mode: BarMode) -> String {
        let used = max(SafeNumber.percent(usedPercent), 0)
        switch mode {
        case .used: return "\(Int(used.rounded())) percent used"
        case .remaining: return "\(Int(max(100 - used, 0).rounded())) percent remaining"
        }
    }

    /// "3 days", "1 day 4 hours", "2 hours 14 minutes", "1 hour", "12 minutes".
    /// Two days or more drop the hours, as nobody plans that finely by ear.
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

    /// Generic window titles read mid-sentence in lower case ("weekly
    /// limit"); ones led by a model name ("Fable weekly") keep their case.
    static func spokenWindowName(_ title: String) -> String {
        let generic = ["Current", "Weekly", "Monthly", "Daily", "Free", "Key"]
        guard let first = title.split(separator: " ").first, generic.contains(String(first)) else { return title }
        return title.prefix(1).lowercased() + title.dropFirst()
    }

    /// The line under a graph: "Resets Sun 9:00 AM · in 3d 21h", or
    /// "Resets 2:20 PM · in 2h 10m" when the reset is later today.
    static func resetLine(resetsAt: Date?, now: Date, calendar: Calendar = .current) -> String? {
        guard let resetsAt, resetsAt > now else { return nil }
        let time = resetsAt.formatted(date: .omitted, time: .shortened)
        let when = calendar.isDate(resetsAt, inSameDayAs: now)
            ? time
            : "\(resetsAt.formatted(.dateTime.weekday(.abbreviated))) \(time)"
        return "Resets \(when) · in \(UsageFormat.countdown(to: resetsAt, from: now))"
    }

    /// The window's start or reset on the time axis: a time for windows up to
    /// a day and a half, a date ("Nov 28") for longer ones.
    static func axisLabel(_ date: Date, windowSeconds: Double) -> String {
        windowSeconds <= 36 * 3_600
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.month(.abbreviated).day())
    }

    /// Which ends of the time axis are labelled next to "Now", which sits at `nowFraction`
    /// of the way. An end too close to "Now" is dropped so the two never overlap. With
    /// `onlyNow` (accessibility text sizes) neither fits; the reset line says when it resets.
    static func axisEdges(nowFraction: Double, onlyNow: Bool) -> (start: Bool, end: Bool) {
        (start: !onlyNow && nowFraction > 0.28, end: !onlyNow && nowFraction < 0.72)
    }

    /// "Now" starts just after its point, or ends just before it near the reset.
    static func nowLabelEndsAtPoint(nowFraction: Double) -> Bool { nowFraction > 0.94 }
}
