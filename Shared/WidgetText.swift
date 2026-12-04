import Foundation

// Strings the widget layouts draw (short labels, countdowns, reasons a window
// can't be shown), as plain functions so tests and the watch complications
// share them. Kept apart from WidgetLayouts.swift because the Mac app
// doesn't compile the layouts.

enum WidgetText {
    static let turnedOff = "Turned off in \(AppConstants.appName)"
    static let notPaired = "Open \(AppConstants.appName) to pair with your computer"

    static func countdown(_ window: UsageWindow, at date: Date) -> String {
        guard let reset = window.resetsAt else { return "—" }
        if reset <= date { return "Reset" }
        return UsageFormat.countdown(to: reset, from: date)
    }

    static func providerName(_ id: ProviderID, _ usage: ProviderUsage?) -> String {
        usage?.name ?? id.displayName
    }

    /// Why a window can't be shown.
    static func unavailable(snapshot: UsageSnapshot?, usage: ProviderUsage?) -> String {
        guard snapshot != nil else { return "No data yet" }
        guard let usage else { return "Not available" }
        if usage.status == "not_signed_in" { return "Not signed in" }
        if usage.isNoPlan { return "No plan limits" }
        if !usage.isOK && usage.windows.isEmpty { return usage.error ?? "Error" }
        return "Not on this plan"
    }

    /// Why the multi-provider widgets have no provider to list.
    static func noProviders(snapshot: UsageSnapshot?, settings: UsageSettings) -> String {
        guard let snapshot else { return "No data yet. Open \(AppConstants.appName) to refresh." }
        let enabled = settings.enabledProviders
        if enabled.isEmpty { return "All providers are turned off in \(AppConstants.appName)." }
        if enabled.contains(where: { snapshot.provider($0)?.status == "not_signed_in" }) {
            return "None of your providers is signed in on your computer."
        }
        return "Your computer isn't reporting any enabled provider."
    }

    /// Enabled providers the snapshot reports and is signed in to: ones with
    /// limits first, then ones that only have a status line, each in
    /// `ProviderID` order. Providers not signed in on the computer are left
    /// out; with eight providers they'd crowd out the ones in use.
    static func visibleProviders(snapshot: UsageSnapshot?, settings: UsageSettings) -> [ProviderID] {
        guard let snapshot else { return [] }
        let reported = settings.enabledProviders.compactMap { id -> (ProviderID, ProviderUsage)? in
            guard let usage = snapshot.provider(id), usage.status != "not_signed_in" else { return nil }
            return (id, usage)
        }
        return reported.filter { !$0.1.windows.isEmpty }.map(\.0)
            + reported.filter { $0.1.windows.isEmpty }.map(\.0)
    }

    /// Every window a provider reports, in display order: 5-hour, weekly,
    /// per-model weekly (Fable), monthly and its per-model or per-feature
    /// windows, daily and its per-model windows, credit limits, then any
    /// window a newer companion adds.
    static func windows(of usage: ProviderUsage?) -> [UsageWindow] {
        guard let usage else { return [] }
        return usage.windows.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }

    /// The one window that stands for a provider: its session window, or, on a
    /// plan without one (Claude Ultra, Codex Pro), the first in display order,
    /// which is the weekly limit rather than a per-model one.
    static func headline(of usage: ProviderUsage?) -> UsageWindow? {
        let ordered = windows(of: usage)
        return ordered.first { $0.kind == "session" } ?? ordered.first
    }

    private static func rank(_ window: UsageWindow) -> Int {
        switch window.id {
        case "five_hour": return 0
        case "weekly": return 10
        case "monthly": return 30
        case "daily": return 40
        case "key_limit": return 50
        default:
            if window.id.hasPrefix("five_hour_") { return 1 }
            if window.id.hasPrefix("weekly_") { return 20 }
            if window.id.hasPrefix("monthly_") { return 31 }
            if window.id.hasPrefix("daily_") { return 41 }
            return window.kind == "model" ? 20 : 60
        }
    }

    /// "5h", "Week", "Fable", "Month", "Day", "Key limit", and for per-model
    /// windows the model's name ("2.5 Pro" for "daily_gemini-2.5-pro").
    static func shortLabel(_ window: UsageWindow) -> String {
        if let slot = WindowSlot(windowID: window.id) { return slot.shortLabel }
        return window.id == "key_limit" ? "Key limit" : ownName(window)
    }

    /// The limit's name under a Usage Limit widget: the chosen slot's ("5-hour limit") when
    /// the window is that slot's, else the window's own ("3-day limit").
    static func longLabel(slot: WindowSlot, window: UsageWindow?) -> String {
        guard let window, window.id != slot.windowID else { return slot.longLabel }
        return WindowSlot(windowID: window.id)?.longLabel ?? window.displayTitle(providerID: nil)
    }

    /// "5h", "Wk", "Fable", "Mo", "Day": Lock Screen rows and gauges.
    static func tinyLabel(_ slot: WindowSlot) -> String {
        switch slot {
        case .fiveHour: return "5h"
        case .weekly: return "Wk"
        case .fable: return "Fable"
        case .monthly: return "Mo"
        case .daily: return "Day"
        }
    }

    /// `tinyLabel(_:)` for any window: "Key" for a credit limit, and the most
    /// telling word of a model's name, e.g. "Pro" for "Gemini 2.5 Pro",
    /// "Lite" for "2.5 Flash-Lite", "Chat" for "Monthly chat".
    static func tinyLabel(_ window: UsageWindow) -> String {
        if let slot = WindowSlot(windowID: window.id) { return tinyLabel(slot) }
        if window.id == "key_limit" { return "Key" }
        // "3-day" is one word: splitting it at the hyphen would show "Day".
        if let length = lengthAbbreviation(window.label) { return length }
        let words = ownName(window)
            .split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" })
            .map(String.init)
        let word = words.last(where: { $0.contains(where: \.isLetter) }) ?? words.last ?? window.label
        return word.count <= 6 ? word.capitalizedFirst : String(word.prefix(5)).capitalizedFirst
    }

    /// A label that ends in a length the companion built, shortened: "3-day" and
    /// "Spark 3-day" give "3d", "12-hour" "12h", "30-minute" "30m". Nil otherwise.
    static func lengthAbbreviation(_ label: String) -> String? {
        guard let word = label.split(separator: " ").last else { return nil }
        let parts = word.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, let amount = Double(parts[0]), amount.isFinite, amount > 0 else { return nil }
        let units = ["second": "s", "minute": "m", "hour": "h", "day": "d"]
        guard let unit = units[String(parts[1])] else { return nil }
        return "\(parts[0])\(unit)"
    }

    /// A window's label without the words its row already implies: the
    /// provider's name and the period. "Gemini 2.5 Pro" → "2.5 Pro",
    /// "Monthly chat" → "Chat".
    private static func ownName(_ window: UsageWindow) -> String {
        let implied = Set(ProviderID.allCases.map { $0.displayName.lowercased() })
            .union(["5-hour", "daily", "weekly", "monthly"])
        var words = window.label.split(separator: " ").map(String.init)
        while words.count > 1, let first = words.first, implied.contains(first.lowercased()) {
            words.removeFirst()
        }
        let name = words.joined(separator: " ")
        return name.isEmpty ? window.id : name.capitalizedFirst
    }

    /// The number alone in the chosen mode ("32%" used, "68%" left), for rows
    /// whose bar already shows which way it reads.
    static func percent(_ window: UsageWindow, mode: BarMode, at date: Date) -> String {
        UsageFormat.percent(mode.value(used: window.effectivePercent(at: date)))
    }

    /// "32%" when showing usage, "68% left" when showing what's left, for
    /// one-line summaries without a bar.
    static func summaryPercent(_ window: UsageWindow, mode: BarMode, at date: Date) -> String {
        let used = window.effectivePercent(at: date)
        return mode == .used ? UsageFormat.percent(used) : mode.percentText(used: used)
    }
}

private extension String {
    /// "chat" → "Chat"; leaves "2.5 Pro" and "GPT-5" alone.
    var capitalizedFirst: String {
        prefix(1).uppercased() + dropFirst()
    }
}
