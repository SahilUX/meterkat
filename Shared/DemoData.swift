import Foundation

/// When the "Try with sample data" demo may run. Demo mode never shares the
/// app with a real client: it is offered only while nothing is paired, and it
/// ends the moment one is.
enum DemoMode {
    /// Whether the "Try with sample data" button may show: nothing is paired, or no paired
    /// client has ever answered (a mistyped address, say), so there are no real numbers to hide.
    static func isAvailable(clients: [PairedClient]) -> Bool {
        clients.allSatisfy { $0.snapshot == nil }
    }

    /// Demo mode is on: the saved flag is set and no client has real numbers. A
    /// flag left over next to a client that has answered is ignored.
    static func isActive(flag: Bool, clients: [PairedClient]) -> Bool {
        flag && isAvailable(clients: clients)
    }
}

/// A fixed, fake usage snapshot for demo mode. It is built from the app's own
/// models (no network, no file in the bundle) and every time in it is an
/// offset from `now`, so a reset is always hours or days away and never
/// goes stale.
///
/// Nothing here is real: the accounts are made up, and the numbers are chosen
/// to show every part of the app. The Claude weekly window is on course to
/// run out before its reset, which shows the "next limit" banner and the
/// projection charts.
enum DemoData {
    /// Shown as the machine's name ("Updated just now from Sample Mac").
    static let host = "Sample Mac"

    static let claudeAccount = "sample.user@example.com"
    static let codexAccount = "sample.user@example.com"
    static let copilotAccount = "sample-user"

    private static let hour: TimeInterval = 3_600
    private static let day: TimeInterval = 86_400
    private static let fiveHours = 18_000
    private static let week = 604_800
    private static let month = 2_592_000

    /// The window's definition: how much is used and how long until it resets.
    private struct Plan {
        var id: String
        var kind: String
        var label: String
        var percent: Double
        var resetsIn: TimeInterval
        var windowSeconds: Int
        /// How much faster usage was recently than long ago. 0 is a steady pace.
        var lateRamp: Double
    }

    private static let claudePlans = [
        Plan(id: "five_hour", kind: "session", label: "5-hour", percent: 32,
             resetsIn: 3 * hour + 12 * 60, windowSeconds: fiveHours, lateRamp: 0.4),
        Plan(id: "weekly", kind: "weekly", label: "Weekly", percent: 75,
             resetsIn: 2 * day + 19 * hour, windowSeconds: week, lateRamp: 1.2),
        Plan(id: "weekly_fable", kind: "model", label: "Fable", percent: 4,
             resetsIn: 2 * day + 19 * hour, windowSeconds: week, lateRamp: 0),
    ]

    private static let codexPlans = [
        Plan(id: "five_hour", kind: "session", label: "5-hour", percent: 14,
             resetsIn: 1 * hour + 50 * 60, windowSeconds: fiveHours, lateRamp: 0),
        Plan(id: "weekly", kind: "weekly", label: "Weekly", percent: 31,
             resetsIn: 4 * day + 6 * hour, windowSeconds: week, lateRamp: 0),
    ]

    private static let copilotPlans = [
        Plan(id: "monthly", kind: "monthly", label: "Premium requests", percent: 38,
             resetsIn: 11 * day + 6 * hour, windowSeconds: month, lateRamp: 0),
    ]

    private static func windows(_ plans: [Plan], now: Date) -> [UsageWindow] {
        plans.map {
            UsageWindow(id: $0.id, kind: $0.kind, label: $0.label, percent: $0.percent,
                        resetsAt: now.addingTimeInterval($0.resetsIn), windowSeconds: $0.windowSeconds)
        }
    }

    static func snapshot(now: Date = .now) -> UsageSnapshot {
        let claude = ProviderUsage(
            id: "claude", name: "Claude", plan: "max", account: claudeAccount, status: "ok", error: nil,
            fetchedAt: now, windows: windows(claudePlans, now: now),
            details: [ProviderDetail(label: "Extra usage", value: "Off · $0.00 of $50.00 this month")],
            breakdown: UsageBreakdown(title: "Weekly usage by product", window: "weekly", asOf: now, rows: [
                BreakdownRow(key: "claude_code", label: "Claude Code", percent: 81),
                BreakdownRow(key: "chat", label: "Chats", percent: 14),
                BreakdownRow(key: "cowork", label: "Cowork", percent: 5),
            ]),
            apiCost: claudeCost(now: now))
        let codex = ProviderUsage(
            id: "openai", name: "ChatGPT Codex", plan: "pro", account: codexAccount, status: "ok", error: nil,
            fetchedAt: now, windows: windows(codexPlans, now: now),
            details: nil, breakdown: nil, apiCost: codexCost(now: now))
        let copilot = ProviderUsage(
            id: "copilot", name: "GitHub Copilot", plan: "pro+", account: copilotAccount, status: "ok", error: nil,
            fetchedAt: now, windows: windows(copilotPlans, now: now),
            details: [ProviderDetail(label: "Premium requests", value: "570 of 1,500 used")],
            breakdown: nil)
        // The companion's own words for a provider it has no sign-in for.
        let openRouter = ProviderUsage(
            id: "openrouter", name: "OpenRouter", plan: nil, account: nil, status: "not_signed_in",
            error: "No OpenRouter key on this machine — run `meterkat config set-key openrouter` or add OpenRouter with `opencode auth login`.",
            fetchedAt: nil, windows: [], details: nil, breakdown: nil)
        return UsageSnapshot(generatedAt: now, host: host, companionVersion: nil,
                             providers: [claude, codex, openRouter, copilot])
    }

    /// The recorded usage behind each window's chart and projection.
    static func history(now: Date = .now) -> UsageHistory {
        var series: [UsageSeries] = []
        let providers = snapshot(now: now).providers
        let sets: [(String, [Plan])] = [
            (providers[0].identityKey, claudePlans),
            (providers[1].identityKey, codexPlans),
            (providers[3].identityKey, copilotPlans),
        ]
        for (key, plans) in sets {
            for plan in plans {
                series.append(UsageSeries(
                    provider: key, window: plan.id,
                    resetsAt: now.addingTimeInterval(plan.resetsIn), windowSeconds: plan.windowSeconds,
                    points: points(for: plan, now: now), prediction: nil))
            }
        }
        return UsageHistory(generatedAt: now, series: series)
    }

    /// Whether a provider key (`ProviderUsage.identityKey`) belongs to the sample accounts.
    static func isSampleProviderKey(_ key: String) -> Bool {
        [claudeAccount, codexAccount, copilotAccount].contains { key.hasSuffix("|" + $0) }
    }

    // MARK: History

    /// `[epochSeconds, percent]` pairs from the start of the window to `now`, rising
    /// to the window's percent. Usage pauses overnight (in the window's own hours,
    /// not the clock's) and speeds up toward the end by `lateRamp`, so the recent
    /// trend is steeper than the average.
    private static func points(for plan: Plan, now: Date) -> [[Double]] {
        let elapsed = Double(plan.windowSeconds) - plan.resetsIn
        guard elapsed > 0 else { return [] }
        let start = now.timeIntervalSince1970 - elapsed
        let step = Double(plan.windowSeconds) / 120
        let hasNights = plan.windowSeconds >= 2 * 86_400

        func weight(at t: TimeInterval) -> Double {
            let fraction = (t - start) / elapsed
            let hoursAgo = (now.timeIntervalSince1970 - t) / hour
            let asleep = hasNights && (14..<22).contains(hoursAgo.truncatingRemainder(dividingBy: 24))
            return (1 + plan.lateRamp * fraction) * (asleep ? 0.15 : 1)
        }

        var times: [TimeInterval] = []
        var t = start
        while t < now.timeIntervalSince1970 - 1 {
            times.append(t)
            t += step
        }
        times.append(now.timeIntervalSince1970)

        var cumulative: [Double] = [0]
        for (a, b) in zip(times, times.dropFirst()) {
            cumulative.append(cumulative.last! + weight(at: (a + b) / 2) * (b - a))
        }
        let scale = plan.percent / cumulative.last!
        return zip(times, cumulative).map { [$0, (($1 * scale) * 10).rounded() / 10] }
    }

    // MARK: Cost and tokens

    private static func period(usd: Double, input: Int, output: Int, cacheRead: Int, cacheWrite: Int,
                               priced: Int, models: [ModelTokens]) -> APICostPeriod {
        APICostPeriod(usd: usd, tokens: input + output + cacheRead + cacheWrite,
                      input: input, output: output, cacheRead: cacheRead, cacheWrite: cacheWrite,
                      priced: priced, unpriced: 0, models: models)
    }

    private static func claudeCost(now: Date) -> APICost {
        let day = period(usd: 38.20, input: 610_000, output: 1_900_000, cacheRead: 88_000_000, cacheWrite: 5_500_000,
                         priced: 410, models: [
                            ModelTokens(model: "claude-fable-5-2", tokens: 71_000_000, usd: 31.40),
                            ModelTokens(model: "claude-sonnet-5-5", tokens: 21_000_000, usd: 6.10),
                            ModelTokens(model: "claude-haiku-5-5", tokens: 4_010_000, usd: 0.70),
                         ])
        let week = period(usd: 214.38, input: 3_400_000, output: 11_200_000, cacheRead: 512_000_000, cacheWrite: 33_000_000,
                          priced: 2_380, models: [
                            ModelTokens(model: "claude-fable-5-2", tokens: 402_000_000, usd: 171.90),
                            ModelTokens(model: "claude-sonnet-5-5", tokens: 121_000_000, usd: 36.20),
                            ModelTokens(model: "claude-haiku-5-5", tokens: 36_600_000, usd: 6.28),
                         ])
        let month = period(usd: 842.15, input: 13_000_000, output: 44_000_000, cacheRead: 2_050_000_000, cacheWrite: 130_000_000,
                           priced: 9_650, models: [
                            ModelTokens(model: "claude-fable-5-2", tokens: 1_580_000_000, usd: 670.40),
                            ModelTokens(model: "claude-sonnet-5-5", tokens: 480_000_000, usd: 143.00),
                            ModelTokens(model: "claude-haiku-5-5", tokens: 177_000_000, usd: 28.75),
                         ])
        let all = period(usd: 2_310.40, input: 36_000_000, output: 121_000_000, cacheRead: 5_700_000_000, cacheWrite: 360_000_000,
                         priced: 26_800, models: [
                            ModelTokens(model: "claude-fable-5-2", tokens: 4_300_000_000, usd: 1_840.00),
                            ModelTokens(model: "claude-sonnet-5-5", tokens: 1_350_000_000, usd: 400.40),
                            ModelTokens(model: "claude-haiku-5-5", tokens: 530_000_000, usd: 70.00),
                         ])
        return APICost(weekUSD: week.usd, monthUSD: month.usd, weekTokens: week.tokens, monthTokens: month.tokens,
                       priced: month.priced, unpriced: 0, since: now.addingTimeInterval(-122 * 86_400),
                       periods: [APICostRange.day.rawValue: day, APICostRange.week.rawValue: week,
                                 APICostRange.month.rawValue: month, APICostRange.all.rawValue: all])
    }

    private static func codexCost(now: Date) -> APICost {
        let day = period(usd: 6.45, input: 380_000, output: 210_000, cacheRead: 9_200_000, cacheWrite: 0,
                         priced: 96, models: [ModelTokens(model: "gpt-6.1-terra", tokens: 9_790_000, usd: 6.45)])
        let week = period(usd: 41.90, input: 2_300_000, output: 1_450_000, cacheRead: 61_000_000, cacheWrite: 0,
                          priced: 640, models: [
                            ModelTokens(model: "gpt-6.1-terra", tokens: 52_000_000, usd: 31.10),
                            ModelTokens(model: "gpt-6.1-sol", tokens: 12_750_000, usd: 10.80),
                         ])
        let month = period(usd: 158.30, input: 9_100_000, output: 5_600_000, cacheRead: 238_000_000, cacheWrite: 0,
                           priced: 2_510, models: [
                            ModelTokens(model: "gpt-6.1-terra", tokens: 201_000_000, usd: 119.20),
                            ModelTokens(model: "gpt-6.1-sol", tokens: 51_700_000, usd: 39.10),
                         ])
        let all = period(usd: 402.75, input: 22_000_000, output: 14_000_000, cacheRead: 610_000_000, cacheWrite: 0,
                         priced: 6_340, models: [
                            ModelTokens(model: "gpt-6.1-terra", tokens: 520_000_000, usd: 301.00),
                            ModelTokens(model: "gpt-6.1-sol", tokens: 126_000_000, usd: 101.75),
                         ])
        return APICost(weekUSD: week.usd, monthUSD: month.usd, weekTokens: week.tokens, monthTokens: month.tokens,
                       priced: month.priced, unpriced: 0, since: now.addingTimeInterval(-96 * 86_400),
                       periods: [APICostRange.day.rawValue: day, APICostRange.week.rawValue: week,
                                 APICostRange.month.rawValue: month, APICostRange.all.rawValue: all])
    }
}
