import Foundation

// Strings the widget layouts draw (short labels, countdowns, reasons a window
// can't be shown), as plain functions so tests and the watch complications
// share them. Kept apart from WidgetLayouts.swift because the Mac app
// doesn't compile the layouts.

/// One account in a multi-provider widget: a provider's only one, or one of several.
struct WidgetAccount: Identifiable, Equatable {
    let provider: ProviderID
    let usage: ProviderUsage

    var id: String { usage.identityKey }

    /// What stands beside the logo: the account when there are several, else the provider.
    func shortName(_ limit: Int) -> String { usage.shortAccount(limit) ?? provider.displayName }

    var spokenName: String { usage.spokenName(provider.displayName) }
}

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
        if usage.status == ProviderUsage.accountNotFound { return "Account not found" }
        if usage.status == ProviderUsage.accountHidden { return turnedOff }
        if usage.status == "not_signed_in" { return "Not signed in" }
        if usage.isNoPlan { return "No plan limits" }
        if !usage.isOK && usage.windows.isEmpty { return usage.error ?? "Error" }
        return "Not on this plan"
    }

    /// Why the multi-provider widgets have no provider to list.
    static func noProviders(snapshot: UsageSnapshot?, settings: UsageSettings) -> String {
        guard let snapshot else { return "No data yet. Open \(AppConstants.appName) to refresh." }
        let enabled = settings.addedProviders(in: snapshot)
        if enabled.isEmpty { return "All providers are turned off in \(AppConstants.appName)." }
        if enabled.contains(where: { snapshot.provider($0)?.status == "not_signed_in" }) {
            return "None of your providers is signed in on your computer."
        }
        return "Your computer isn't reporting any enabled provider."
    }

    /// The accounts of the enabled providers the snapshot reports and is signed in to: ones with
    /// limits first, then ones that only have a status line, each in
    /// the order chosen in Settings. Providers not signed in on the computer are left
    /// out; with eight providers they'd crowd out the ones in use.
    static func visibleAccounts(snapshot: UsageSnapshot?, settings: UsageSettings) -> [WidgetAccount] {
        guard let snapshot else { return [] }
        let providers = settings.ordered(settings.enabledProviders, in: snapshot).map { id in
            snapshot.providers.filter { $0.id == id.rawValue && $0.status != "not_signed_in" }
                .map { WidgetAccount(provider: id, usage: $0) }
        }
        func hasWindows(_ accounts: [WidgetAccount]) -> Bool { accounts.contains { !$0.usage.windows.isEmpty } }
        return providers.filter(hasWindows).flatMap { $0 } + providers.filter { !hasWindows($0) }.flatMap { $0 }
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

    static func overviewWindow(of usage: ProviderUsage?, at date: Date) -> UsageWindow? {
        guard let headline = headline(of: usage) else { return nil }
        return windows(of: usage).reduce(headline) { best, candidate in
            let percent = candidate.effectivePercent(at: date)
            return percent >= 90 && percent > best.effectivePercent(at: date) ? candidate : best
        }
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

    /// The `count` of `windows` a small widget has room for. A limit at 90% or more that would be hidden
    /// takes the place of the last shown one that isn't; the order stays. Mirrors `widgetOrder` on Android.
    static func rows(_ windows: [UsageWindow], count: Int, at date: Date) -> [UsageWindow] {
        visibleRows(windows, count: count) { $0.effectivePercent(at: date) >= 90 }
    }

    static func accountRows(_ accounts: [WidgetAccount], count: Int, at date: Date) -> [WidgetAccount] {
        visibleRows(accounts, count: count) {
            (overviewWindow(of: $0.usage, at: date)?.effectivePercent(at: date) ?? 0) >= 90
        }
    }

    private static func visibleRows<Row>(_ rows: [Row], count: Int, isUrgent: (Row) -> Bool) -> [Row] {
        var shown = Array(rows.indices.prefix(count))
        for index in rows.indices.dropFirst(count) where isUrgent(rows[index]) {
            guard let out = shown.lastIndex(where: { !isUrgent(rows[$0]) }) else { break }
            shown.remove(at: out)
            shown.append(index)
        }
        return shown.sorted().map { rows[$0] }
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

    // MARK: 2026 redesign text

    /// "used" or "left": the small word after a widget's leading value.
    static func valueSuffix(_ mode: BarMode) -> String {
        mode == .used ? "used" : "left"
    }

    /// "Claude · 5-hour limit": the provider and window a number belongs to,
    /// as one line. A window the slot doesn't name uses its own title.
    static func providerWindow(_ id: ProviderID, usage: ProviderUsage?, window: UsageWindow) -> String {
        "\(providerName(id, usage)) · \(windowName(window, providerID: id))"
    }

    /// "5-hour limit", "Weekly limit", "Fable weekly": the window's name without its provider.
    static func windowName(_ window: UsageWindow, providerID: ProviderID?) -> String {
        if let slot = WindowSlot(windowID: window.id) { return slot.longLabel }
        return window.displayTitle(providerID: providerID?.rawValue)
    }

    /// "Cached · 12 min ago": how old a cached reading is.
    static func cacheAge(since date: Date, now: Date) -> String {
        let seconds = max(0, SafeNumber.seconds(now.timeIntervalSince(date)))
        let minutes = seconds / 60
        if minutes < 1 { return "Cached · just now" }
        if minutes < 60 { return "Cached · \(minutes) min ago" }
        let hours = minutes / 60
        if hours < 24 { return "Cached · \(hours) hr ago" }
        return "Cached · \(hours / 24) d ago"
    }

    /// When the oldest cached reading among `usages` was taken, or nil when each of them is fresh.
    /// `isStale` marks the whole snapshot as cached; otherwise only a provider that says so counts,
    /// so one with an expired sign-in doesn't mark the others.
    static func cachedAt(_ usages: [ProviderUsage?], snapshot: UsageSnapshot?, isStale: Bool) -> Date? {
        usages.compactMap { readingDate($0, snapshot: snapshot, cachedOnly: !isStale) }.min()
    }

    /// When a provider's reading was taken; nil without one, or when only cached ones are asked for and it's fresh.
    private static func readingDate(_ usage: ProviderUsage?, snapshot: UsageSnapshot?, cachedOnly: Bool) -> Date? {
        guard let snapshot, let usage, !usage.windows.isEmpty,
              usage.isStale || !cachedOnly else { return nil }
        return usage.fetchedAt ?? snapshot.generatedAt
    }

    /// Longer names don't fit beside the age in the medium widget.
    private static let longestCacheLineName = 14

    /// The multi-provider widgets' cache line. Every reading cached: "Cached · 12 min ago", or
    /// "Cached · up to 3 d ago" when their ages differ. Only some: "Gemini cached · 3 d ago" or
    /// "2 cached · up to 3 d ago". Nil when none is.
    static func cacheLine(_ accounts: [WidgetAccount], snapshot: UsageSnapshot?, isStale: Bool, now: Date) -> String? {
        let cached = accounts.compactMap { account in
            readingDate(account.usage, snapshot: snapshot, cachedOnly: !isStale).map { (account: account, date: $0) }
        }
        guard let oldest = cached.map(\.date).min(), let newest = cached.map(\.date).max() else { return nil }
        var line = cacheAge(since: oldest, now: now)
        if line != cacheAge(since: newest, now: now) {
            line = line.replacingOccurrences(of: " · ", with: " · up to ")
        }
        let all = accounts.filter { readingDate($0.usage, snapshot: snapshot, cachedOnly: false) != nil }.count
        if cached.count == all { return line }
        let name = cached[0].account.shortName(longestCacheLineName)
        let who = cached.count == 1 && name.count <= longestCacheLineName ? name : String(cached.count)
        return who + " c" + line.dropFirst()
    }

    /// The one line under a Lock Screen value: "Resets in 2h 10m", with " · cached" for a cached
    /// reading, or the cache age when there is no reset to name.
    static func resetAndCache(_ window: UsageWindow, generatedAt: Date?, isStale: Bool, now: Date) -> String {
        if window.resetsAt != nil { return UsageFormat.resetText(window, now: now) + (isStale ? " · cached" : "") }
        if isStale, let generatedAt { return cacheAge(since: generatedAt, now: now) }
        return "No reset time"
    }

    /// The account and window a widget leads with: the most-used overview window of the
    /// visible accounts (the one closest to running out), the first on a tie.
    static func leading(snapshot: UsageSnapshot?, settings: UsageSettings, at date: Date)
        -> (account: WidgetAccount, window: UsageWindow)? {
        var best: (account: WidgetAccount, window: UsageWindow)?
        for account in visibleAccounts(snapshot: snapshot, settings: settings) {
            guard let window = overviewWindow(of: account.usage, at: date) else { continue }
            if best == nil || window.effectivePercent(at: date) > best!.window.effectivePercent(at: date) {
                best = (account, window)
            }
        }
        return best
    }

    /// What VoiceOver reads for one widget value, following `UsageGraphText`.
    static func spoken(provider: String?, window: UsageWindow, title: String, mode: BarMode,
                       generatedAt: Date?, isStale: Bool, now: Date) -> String {
        UsageGraphText.spokenSummary(provider: provider, window: title,
                                     usedPercent: window.reportedPercent(at: now), mode: mode,
                                     resetsAt: window.resetsAt, updatedAt: isStale ? generatedAt : nil,
                                     isCached: isStale, now: now)
    }

    /// A widget's leading value in the chosen mode: "42%" used, "58%" left. Used mode shows
    /// a reported value over 100 as it is ("112%"); left never drops below 0.
    static func value(_ window: UsageWindow, mode: BarMode, at date: Date) -> String {
        UsageFormat.percent(mode.value(used: window.reportedPercent(at: date)))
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
