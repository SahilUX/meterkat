import Foundation

// Pure logic behind the Apple Watch complications: reading the Watch's payload
// as a snapshot, choosing which limit a complication shows, when its timeline
// changes, and the text it draws. The widget extension only draws.

extension WatchUsage {
    /// The payload for a snapshot (the iPhone's side), as `settings` shows it. `isSample` marks the demo data.
    init(snapshot full: UsageSnapshot, settings: UsageSettings = UsageSettings(), isSample: Bool = false, now: Date = .now) {
        let snapshot = settings.displayed(full)
        let hiddenAccounts = settings.hiddenAccounts(in: full).map {
            WatchProvider(id: $0.id, name: $0.name, status: ProviderUsage.accountHidden, windows: [],
                          account: $0.account, accountNames: $0.namesForWatch)
        }
        hidden = hiddenAccounts.isEmpty ? nil : hiddenAccounts
        self.isSample = isSample ? true : nil
        updatedAt = snapshot.generatedAt
        providers = snapshot.providers.map { provider in
            WatchProvider(id: provider.id, name: provider.name, status: provider.status,
                          // Display order, so the Watch app's headline (its first window) is the
                          // session, or the weekly limit on a plan without one.
                          windows: WidgetText.windows(of: provider).map {
                WatchWindow(id: $0.id, label: $0.label, percent: $0.effectivePercent(at: now), resetsAt: $0.resetsAt,
                            reportedPercent: $0.reportedPercent(at: now))
            }, account: provider.accountTitle, accountNames: provider.namesForWatch)
        }
    }

    /// The payload as a snapshot, so the widget helpers (`WidgetText`, `UsageFormat`) can read
    /// it. The payload doesn't carry window lengths, so these windows have no pace marker.
    var snapshot: UsageSnapshot {
        let peers = Dictionary(grouping: providers, by: \.id).mapValues { $0.map { AccountPeer(name: $0.account) } }
        var positions: [String: Int] = [:]
        return UsageSnapshot(
            generatedAt: updatedAt, host: nil, companionVersion: nil,
            providers: providers.map { provider in
                let accounts = peers[provider.id] ?? []
                let position = positions[provider.id, default: 0]
                positions[provider.id] = position + 1
                return Self.usage(provider, peers: accounts.count > 1 ? accounts : nil, position: position)
            })
    }

    /// The hidden accounts as `UsageSnapshot.choosing` takes them.
    var hiddenAccounts: [ProviderUsage] {
        (hidden ?? []).map { Self.usage($0, peers: nil, position: 0) }
    }

    private static func usage(_ provider: WatchProvider, peers: [AccountPeer]?, position: Int) -> ProviderUsage {
                ProviderUsage(
                    id: provider.id, name: provider.name, plan: nil, account: provider.account, status: provider.status,
                    error: nil, fetchedAt: nil,
                    windows: provider.windows.map {
                        // `shownPercent`, not the capped `percent`: complication text reads
                        // `reportedPercent(at:)` and must show over-limit usage, while gauges
                        // read `effectivePercent(at:)`, which caps at 100 itself.
                        UsageWindow(id: $0.id, kind: WatchComplication.kind(ofWindow: $0.id), label: $0.label,
                                    percent: $0.shownPercent, resetsAt: $0.resetsAt, windowSeconds: nil)
                    },
                    details: nil, breakdown: nil, accountNames: provider.accountNames,
                    accountPeers: peers, accountPosition: peers == nil ? nil : position)
    }
}

private extension ProviderUsage {
    var namesForWatch: [String]? {
        if let accountNames { return accountNames }
        guard let account, !account.isEmpty else { return nil }
        return [Self.normalized(account)]
    }
}

/// Which limit a complication shows. A nil part is "most used".
struct WatchLimitChoice: Equatable {
    /// Nil: whichever provider has the most-used limit.
    var provider: ProviderID?
    /// Nil: the provider's most-used limit.
    var slot: WindowSlot?
    /// Nil: whichever of the provider's accounts has the most-used limit.
    var account: String? = nil

    static let mostUsed = WatchLimitChoice(provider: nil, slot: nil)

    /// The chosen account; the setting can come back empty.
    var namedAccount: String? { account.flatMap { $0.isEmpty ? nil : $0 } }
}

/// The limit a complication draws.
struct WatchLimit: Equatable {
    var provider: ProviderUsage
    var window: UsageWindow

    /// "Claude", "ChatGPT": the short name for tight spaces, falling back to the
    /// name the iPhone sent for a provider this build doesn't know.
    var shortName: String {
        provider.providerID?.displayName ?? provider.name
    }

    /// "Claude work", or "Claude" for the provider's only account.
    func name(account limit: Int) -> String {
        provider.shortAccount(limit).map { "\(shortName) \($0)" } ?? shortName
    }

    /// "5h #2": the window and, beside other accounts, which one it is.
    var tinyLabel: String {
        WidgetText.tinyLabel(window) + (provider.accountNumber.map { " #\($0)" } ?? "")
    }
}

/// Why a complication has no limit to draw, although the iPhone has synced.
struct WatchUnavailable: Equatable {
    /// "Claude: off", "Claude second.account".
    var title: String
    /// "Account not found"; nil when the title says it all.
    var reason: String?
    /// "Off" or "N/A", in place of the percentage.
    var value: String

    var text: String { reason.map { "\(title): \($0)" } ?? title }
    /// Longest first, for the inline complication.
    var inlineVariants: [String] {
        guard reason != nil else { return [title, value] }
        return [text, "\(title): \(value == "Off" ? "off" : "no data")", value]
    }
}

enum WatchComplication {
    /// Entries tick the reset countdown down this often.
    static let tick: TimeInterval = 15 * 60
    /// How far ahead a timeline reaches before the system asks for a new one.
    static let horizon: TimeInterval = 12 * 3600
    /// After this long without a payload, the numbers are marked as old.
    static let staleAfter: TimeInterval = 3 * 3600

    /// Window kinds the iPhone's snapshot uses; the payload only carries the id.
    static func kind(ofWindow id: String) -> String {
        switch id {
        case "five_hour": return "session"
        case "weekly": return "weekly"
        case "monthly": return "monthly"
        case "daily": return "daily"
        case "key_limit": return "credit"
        default:
            let modelPrefixes = ["five_hour_", "weekly_", "monthly_", "daily_"]
            return modelPrefixes.contains { id.hasPrefix($0) } ? "model" : "other"
        }
    }

    // MARK: Choosing

    /// The limit `choice` points at, as of `date`.
    ///
    /// - "Most used" (no provider) is the limit with the highest percentage across all
    ///   providers, so a window that has just reset (0%) gives way to the next one.
    /// - A slot the provider doesn't report shows what a Home Screen widget would
    ///   (`ProviderUsage.widgetWindow(for:)`: Claude Ultra's 5-hour slot shows its weekly limit),
    ///   else the provider's most-used limit (Gemini has only a daily one), so switching
    ///   providers never leaves a blank complication.
    /// - Nil when the provider isn't in the payload or has no limits.
    static func resolve(_ choice: WatchLimitChoice, in snapshot: UsageSnapshot, at date: Date) -> WatchLimit? {
        let candidates = snapshot.providers.filter { !$0.windows.isEmpty }
        guard let id = choice.provider else { return mostUsed(in: candidates, at: date) }
        let accounts = candidates.filter { provider in
            provider.id == id.rawValue && (choice.namedAccount.map(provider.isNamed) ?? true)
        }
        if let slot = choice.slot {
            let limits = accounts.compactMap { account in account.widgetWindow(for: slot).map { WatchLimit(provider: account, window: $0) } }
            if let limit = mostUsed(limits, at: date) { return limit }
        }
        return mostUsed(in: accounts, at: date)
    }

    /// What to say when `resolve` finds nothing: the provider or the account is off, or the account is gone.
    static func unavailable(_ choice: WatchLimitChoice, usage: WatchUsage?, enabledProviderIDs: [String]?) -> WatchUnavailable? {
        guard let provider = choice.provider else { return nil }
        if enabledProviderIDs?.contains(provider.rawValue) == false {
            return WatchUnavailable(title: "\(provider.displayName): off", value: "Off")
        }
        guard let usage, let account = choice.namedAccount,
              let entry = usage.snapshot.choosing(account: account, of: provider, hidden: usage.hiddenAccounts).provider(provider)
        else { return nil }
        let title = "\(provider.displayName) \(AccountName.short([account], at: 0, limit: 14))"
        switch entry.status {
        case ProviderUsage.accountHidden: return WatchUnavailable(title: title, reason: "Turned off in Meterkat", value: "Off")
        case ProviderUsage.accountNotFound: return WatchUnavailable(title: title, reason: "Account not found", value: "N/A")
        default: return nil
        }
    }

    private static func mostUsed(in providers: [ProviderUsage], at date: Date) -> WatchLimit? {
        mostUsed(providers.flatMap { provider in
            WidgetText.windows(of: provider).map { WatchLimit(provider: provider, window: $0) }
        }, at: date)
    }

    private static func mostUsed(_ limits: [WatchLimit], at date: Date) -> WatchLimit? {
        var best: WatchLimit?
        var bestPercent = -1.0
        for limit in limits {
            let percent = limit.window.effectivePercent(at: date)
            // Strictly greater: on a tie the first provider and window win.
            if percent > bestPercent {
                best = limit
                bestPercent = percent
            }
        }
        return best
    }

    // MARK: Timeline

    /// When the complication needs a new entry: now, every `tick` until the horizon, each
    /// reset in that stretch (so the gauge drops to 0% and the text says "Reset" on time), and
    /// the moment the payload turns old.
    static func entryDates(for usage: WatchUsage?, from now: Date) -> [Date] {
        let end = now.addingTimeInterval(horizon)
        var dates: Set<Date> = [now]
        var next = now.addingTimeInterval(tick)
        while next <= end {
            dates.insert(next)
            next = next.addingTimeInterval(tick)
        }
        if let usage {
            for window in usage.providers.flatMap(\.windows) {
                if let reset = window.resetsAt, reset > now, reset <= end { dates.insert(reset) }
            }
            let staleAt = usage.updatedAt.addingTimeInterval(staleAfter)
            if staleAt > now, staleAt <= end { dates.insert(staleAt) }
        }
        return dates.sorted()
    }

    static func isStale(_ usage: WatchUsage, at date: Date) -> Bool {
        date.timeIntervalSince(usage.updatedAt) >= staleAfter
    }

    /// For the Smart Stack: a limit near its cap is worth surfacing; a quiet one isn't.
    /// 0...100, following the ring's own colour thresholds (60% and 85%).
    static func relevanceScore(percent: Double, isStale: Bool) -> Float {
        if isStale { return 0 }
        switch percent {
        case ..<60: return Float(percent / 4)
        case ..<85: return 50
        default: return 100
        }
    }

    // MARK: Text

    static let notSynced = "Open Meterkat on iPhone"

    /// "Claude 32% · 2h 14m", longest first; the widget shows the first that fits.
    /// Sample data starts with "Sample" so it is never mistaken for a real account.
    static func inlineVariants(limit: WatchLimit?, choice: WatchLimitChoice, isSample: Bool,
                               at date: Date) -> [String] {
        guard let limit else {
            if let provider = choice.provider { return ["\(provider.displayName): no data"] }
            return [notSynced]
        }
        let percent = UsageFormat.percent(limit.window.reportedPercent(at: date))
        let countdown = WidgetText.countdown(limit.window, at: date)
        let sample = isSample ? "Sample " : ""
        let name = limit.name(account: 14)
        var variants = ["\(sample)\(name) \(percent) · \(countdown)", "\(sample)\(name) \(percent)"]
        if let number = limit.provider.accountNumber { variants.append("\(sample)\(limit.shortName) #\(number) \(percent)") }
        if isSample { variants.append("Sample \(percent)") }
        return variants
    }

    /// The reset text under the percentage in a small gauge: "2h 14m", "Reset", or "—".
    static func countdown(_ window: UsageWindow, at date: Date) -> String {
        WidgetText.countdown(window, at: date)
    }

    /// What a screen reader says for a limit: "Claude, weekly limit, 62 percent used,
    /// resets in 3 days".
    static func spokenSummary(_ limit: WatchLimit, at date: Date) -> String {
        UsageGraphText.spokenSummary(
            provider: limit.provider.spokenName(limit.shortName),
            window: WidgetText.windowName(limit.window, providerID: limit.provider.providerID),
            usedPercent: limit.window.reportedPercent(at: date), mode: .used,
            resetsAt: limit.window.resetsAt, updatedAt: nil, now: date)
    }
}
