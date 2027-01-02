import Foundation

/// JSON contract served by the companion at `GET /v1/usage`.
/// Keep in sync with `companion/meterkat.py`.
struct UsageSnapshot: Codable, Equatable {
    var generatedAt: Date
    var host: String?
    var companionVersion: String?
    var providers: [ProviderUsage]
    /// Stays the same when the computer's addresses change.
    var companionId: String? = nil

    /// The provider's first entry: its primary account when it has several.
    func provider(_ id: ProviderID) -> ProviderUsage? {
        providers.first { $0.id == id.rawValue }
    }

    /// The providers with more than one signed-in account here.
    private var idsWithSeveralAccounts: Set<String> {
        Set(Dictionary(grouping: providers.filter { $0.account != nil }, by: \.id).filter { $0.value.count > 1 }.keys)
    }

    /// The accounts a widget can be set to: those of `id`, or of every provider without one, when it has several.
    func accountChoices(of id: ProviderID?) -> [String] {
        let several = idsWithSeveralAccounts
        var seen = Set<String>()
        return providers.filter { several.contains($0.id) && (id == nil || $0.id == id?.rawValue) }
            .compactMap(\.account).filter { seen.insert($0.lowercased()).inserted }
    }

    /// This snapshot with only `account` left of `id`'s accounts, for a widget set to it. In place of an
    /// account `id` doesn't have is an entry that says so, never another account's numbers.
    /// `hidden` are the accounts Settings hides, which are no longer in here.
    func choosing(account: String?, of id: ProviderID, hidden: [ProviderUsage] = []) -> UsageSnapshot {
        guard let account, !account.isEmpty else { return self }
        var result = self
        result.providers = providers.filter { $0.id != id.rawValue || $0.isNamed(account) }
        if result.provider(id) == nil {
            let isHidden = hidden.contains { $0.id == id.rawValue && $0.isNamed(account) }
            result.providers.append(ProviderUsage(id: id.rawValue, name: provider(id)?.name ?? id.displayName, account: account,
                                                  status: isHidden ? ProviderUsage.accountHidden : ProviderUsage.accountNotFound,
                                                  windows: [], accountPeers: [AccountPeer(name: account)], accountPosition: 0))
        }
        return result
    }
}

enum ProviderID: String, CaseIterable, Codable, Identifiable {
    case claude
    case openai
    case opencode
    case openrouter
    case copilot
    case gemini
    case cursor
    case zai
    case kimi
    case minimax
    case bailian
    case deepseek
    case tokenharbor
    case antigravity

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .openai: return "ChatGPT"
        case .opencode: return "OpenCode"
        case .openrouter: return "OpenRouter"
        case .copilot: return "Copilot"
        case .gemini: return "Gemini"
        case .cursor: return "Cursor"
        case .zai: return "Z.ai"
        case .kimi: return "Moonshot Kimi"
        case .minimax: return "MiniMax"
        case .bailian: return "Alibaba Coding Plan"
        case .deepseek: return "DeepSeek API"
        case .tokenharbor: return "Token Harbor"
        case .antigravity: return "Antigravity"
        }
    }

    /// Windows this provider can report, in display order. Used for
    /// settings (e.g. which resets to announce) before any data arrives.
    var knownSlots: [WindowSlot] {
        switch self {
        case .claude: return [.fiveHour, .weekly, .fable]
        case .openai: return [.fiveHour, .weekly]
        case .opencode: return [.fiveHour, .weekly, .monthly]
        case .openrouter: return [.daily]
        case .copilot: return [.monthly]
        case .gemini: return [.daily]
        case .cursor: return [.weekly, .monthly]
        case .zai: return [.fiveHour, .weekly, .monthly]
        case .kimi: return [.fiveHour, .weekly, .monthly]
        case .minimax: return [.fiveHour, .weekly]
        case .bailian: return [.fiveHour, .weekly, .monthly]
        case .deepseek: return []
        case .tokenharbor: return [.weekly]
        case .antigravity: return [.fiveHour, .weekly]
        }
    }
}

struct AccountPeer: Codable, Equatable {
    var name: String?
}

struct ProviderUsage: Codable, Equatable, Identifiable {
    var id: String            // "claude" | "openai" | "opencode"
    var name: String          // "Claude" | "ChatGPT" | "OpenCode Go"
    var plan: String?         // "max", "pro", "plus", "go", ...
    /// The plan's display name ("Ultra", "Pro Max"). Companion 2.5.18+, Claude and Codex only.
    var planName: String? = nil
    /// True when the companion has never been checked against a real account of this provider.
    /// Absent from older companions and from providers that were tested.
    var untested: Bool? = nil
    var account: String?      // email if known
    var status: String        // "ok" | "error" | "not_signed_in" | "no_plan"
    var error: String?        // human-readable detail for any non-ok status
    var fetchedAt: Date?
    var windows: [UsageWindow]
    /// Extra facts worth showing (credits, spend, local stats). Companion 1.3+.
    var details: [ProviderDetail]?
    /// Where usage went, e.g. Claude's 7-day split across Claude Code,
    /// Chats and Cowork. Companion 1.3+.
    var breakdown: UsageBreakdown?
    /// Estimated standard API cost from CLI token logs, summed across every
    /// computer signed in to this account.
    var apiCost: APICost? = nil
    /// The last good usage, re-served because the CLI's token expired
    /// (`error` says so). `fetchedAt` is when it was fetched.
    var stale: Bool? = nil
    /// Sent when `account` is missing or only a label ("work"), which can mean another account on
    /// another computer: the same value is the same account, a different one isn't. Companion 2.5.49+.
    var accountIdentity: String? = nil
    /// The computer's short id for the account; nil for one it can't tell apart.
    var accountId: String? = nil
    /// The name the computer uses, when combining several gave the account another one. Added by the phone,
    /// like the next two.
    var reportedAccount: String? = nil
    /// The account's first name, which `identityKey` keeps when `account` changes. See `AccountNames`.
    var accountKey: String? = nil
    /// Every name the account has had here, lowercased.
    var accountNames: [String]? = nil
    /// The names of the provider's visible accounts in display order and this one's place among them,
    /// when there are several. Set by `UsageSettings.displayed`.
    var accountPeers: [AccountPeer]? = nil
    var accountPosition: Int? = nil
    /// Added by the phone when combining multiple companions.
    var sourceClientID: UUID? = nil
    var sourceClientName: String? = nil
    var sourceIsStale: Bool? = nil
    /// The computer reported no account, and `ClientMerge` filled in the only one the others report.
    var accountIsAssumed: Bool? = nil

    /// The status of the entry `choosing(account:of:)` puts in for an account that is gone.
    static let accountNotFound = "account_not_found"
    /// The same for one that is hidden in Settings.
    static let accountHidden = "account_hidden"

    /// Opens the app on this provider's page, or on the first page once the provider has gone.
    var appURL: URL? { Self.appURL(identityKey: identityKey) }

    static func appURL(identityKey: String) -> URL? {
        var link = URLComponents(string: "meterkat://open")
        link?.queryItems = [URLQueryItem(name: "provider", value: identityKey)]
        return link?.url
    }

    /// The provider an `appURL` names.
    static func identityKey(inAppURL url: URL) -> String? {
        guard url.scheme == "meterkat", url.host == "open" else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "provider" }?.value
    }

    /// Same provider and account on two computers represent one usage source.
    var identityKey: String {
        let accountKey = accountKey ?? Self.normalized(account)
        return accountKey.isEmpty ? Self.unknownIdentityKey(providerID: id) : "\(id)|\(accountKey)"
    }

    static func normalized(_ account: String?) -> String {
        account?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
    }

    /// Whether a widget or setting that keeps `name` means this account.
    func isNamed(_ name: String) -> Bool {
        let name = Self.normalized(name)
        return accountNames?.contains(name) ?? (Self.normalized(account) == name)
    }

    private static func unknownIdentityKey(providerID: String) -> String { "\(providerID)|unknown" }

    var alertID: String { Self.alertID(providerID: id, identityKey: identityKey) }

    /// The account a limit alert is about. An assumed account may be someone else's, so it counts as unknown.
    /// An account without a name that the computer tells apart by `accountIdentity` is known.
    var limitAlertID: String {
        if accountIsAssumed == true { return Self.unknownAlertID(providerID: id) }
        return accountIdentity != nil && alertID == Self.unknownAlertID(providerID: id) ? Self.namelessAlertID(providerID: id) : alertID
    }

    static func namelessAlertID(providerID: String) -> String {
        alertID(providerID: providerID, identityKey: "\(providerID)|=nameless")
    }

    static func unknownAlertID(providerID: String) -> String {
        alertID(providerID: providerID, identityKey: unknownIdentityKey(providerID: providerID))
    }

    static func alertID(providerID: String, identityKey: String) -> String {
        providerID + "_" + identityKey.utf8.map { String(format: "%02x", $0) }.joined()
    }

    /// The plan as shown: `planName` as the companion wrote it, else `plan` capitalized
    /// ("Max", "Pro+"). Nil when the companion reports neither.
    var planLabel: String? {
        if let name = planName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
        guard let plan, !plan.isEmpty else { return nil }
        return plan.capitalized
    }

    /// Shown as an "Untested" badge. False when the companion doesn't send `untested`.
    var isUntested: Bool { untested == true }

    var isOK: Bool { status == "ok" }
    /// Old data: the companion's token expired, or the phone couldn't reach that computer.
    var isStale: Bool { stale == true || sourceIsStale == true }
    /// Signed in, but the account has no plan with limits (e.g. OpenCode
    /// Zen pay-as-you-go without Go). Show neutrally, not as an error.
    var isNoPlan: Bool { status == "no_plan" }
    var providerID: ProviderID? { ProviderID(rawValue: id) }

    func window(_ slot: WindowSlot) -> UsageWindow? {
        windows.first { $0.id == slot.windowID }
    }

    /// The window a widget set to `slot` shows: the one with that id. OpenAI
    /// changes its Codex window lengths, so when it no longer reports that id
    /// the window closest in length stands in (a Daily widget moves to the
    /// 5-hour window rather than going blank). Claude Ultra has no 5-hour
    /// window, so a Claude 5-hour widget shows the weekly limit when no session
    /// window is reported. A Cursor plan has a weekly or a monthly allowance,
    /// so each stands in for the other. Other providers don't fall back.
    func widgetWindow(for slot: WindowSlot) -> UsageWindow? {
        if let exact = window(slot) { return exact }
        if providerID == .claude {
            guard slot == .fiveHour, !windows.contains(where: { $0.kind == "session" }) else { return nil }
            return window(.weekly)
        }
        if providerID == .cursor {
            return slot == .weekly ? window(.monthly) : slot == .monthly ? window(.weekly) : nil
        }
        guard providerID == .openai, let target = slot.nominalSeconds else { return nil }
        let candidates = windows.filter { $0.kind != "model" && ($0.windowSeconds ?? 0) > 0 }
        return candidates.min { lhs, rhs in
            abs(log(Double(lhs.windowSeconds ?? 1) / target)) < abs(log(Double(rhs.windowSeconds ?? 1) / target))
        }
    }
}

struct APICost: Codable, Equatable {
    var weekUSD: Double
    var monthUSD: Double
    /// All tokens in the period, priced or not. Companion 2.1+.
    var weekTokens: Int? = nil
    var monthTokens: Int? = nil
    var priced: Int
    var unpriced: Int
    /// Computers summed into this total. Set by the phone when combining.
    var machines: Int? = nil
    /// The oldest log entry counted in the all-time period. Companion 2.2+.
    var since: Date? = nil
    /// The last day whose all-time totals come from Claude Code's /stats
    /// history rather than its logs, which it deletes after a while.
    var estimatedThrough: Date? = nil
    /// Totals keyed by `APICostRange.rawValue`. Companion 2.2+.
    var periods: [String: APICostPeriod]? = nil

    /// The totals for a range, if the companion reports them. Companions
    /// before 2.2 only cover 7 and 30 days, without the token split.
    func period(_ range: APICostRange) -> APICostPeriod? {
        if let periods { return periods[range.rawValue] }
        switch range {
        case .week: return APICostPeriod(usd: weekUSD, tokens: weekTokens, priced: priced, unpriced: unpriced)
        case .month: return APICostPeriod(usd: monthUSD, tokens: monthTokens, priced: priced, unpriced: unpriced)
        case .day, .all: return nil
        }
    }

    /// Two computers' totals for the same account, summed.
    func adding(_ other: APICost) -> APICost {
        var total = self
        total.weekUSD += other.weekUSD
        total.monthUSD += other.monthUSD
        if let tokens = other.weekTokens { total.weekTokens = (total.weekTokens ?? 0) + tokens }
        if let tokens = other.monthTokens { total.monthTokens = (total.monthTokens ?? 0) + tokens }
        total.priced += other.priced
        total.unpriced += other.unpriced
        total.machines = (machines ?? 1) + (other.machines ?? 1)
        total.since = [since, other.since].compactMap { $0 }.min()
        total.estimatedThrough = [estimatedThrough, other.estimatedThrough].compactMap { $0 }.max()
        if let mine = periods, let theirs = other.periods {
            total.periods = mine.merging(theirs) { $0.adding($1) }
        } else {
            // A machine on an older companion can't fill in every range.
            total.periods = nil
        }
        return total
    }
}

/// The ranges the API cost and token stats can be shown for.
enum APICostRange: String, CaseIterable, Identifiable {
    case day
    case week
    case month
    case all

    var id: String { rawValue }

    var label: String {
        switch self {
        case .day: return "24h"
        case .week: return "7d"
        case .month: return "30d"
        case .all: return "All"
        }
    }

    var longLabel: String {
        switch self {
        case .day: return "last 24 hours"
        case .week: return "last 7 days"
        case .month: return "last 30 days"
        case .all: return "all time"
        }
    }
}

/// Tokens and estimated cost for one range of local CLI logs.
struct APICostPeriod: Codable, Equatable {
    var usd: Double
    /// All tokens, priced or not. Nil from companions before 2.1.
    var tokens: Int?
    /// The split by kind. Companion 2.2+.
    var input: Int? = nil
    var output: Int? = nil
    var cacheRead: Int? = nil
    var cacheWrite: Int? = nil
    /// Requests whose model has a listed price, and those without one.
    var priced: Int
    var unpriced: Int
    /// The models with the most tokens, most first. Companion 2.2+.
    var models: [ModelTokens]? = nil

    var requests: Int { priced + unpriced }

    func adding(_ other: APICostPeriod) -> APICostPeriod {
        func sum(_ a: Int?, _ b: Int?) -> Int? { a == nil && b == nil ? nil : (a ?? 0) + (b ?? 0) }
        var byName: [String: ModelTokens] = [:]
        for model in (models ?? []) + (other.models ?? []) {
            if let existing = byName[model.model] {
                byName[model.model] = ModelTokens(
                    model: model.model,
                    tokens: existing.tokens + model.tokens,
                    usd: existing.usd == nil && model.usd == nil ? nil : (existing.usd ?? 0) + (model.usd ?? 0))
            } else {
                byName[model.model] = model
            }
        }
        return APICostPeriod(
            usd: usd + other.usd,
            tokens: sum(tokens, other.tokens),
            input: sum(input, other.input),
            output: sum(output, other.output),
            cacheRead: sum(cacheRead, other.cacheRead),
            cacheWrite: sum(cacheWrite, other.cacheWrite),
            priced: priced + other.priced,
            unpriced: unpriced + other.unpriced,
            models: models == nil && other.models == nil ? nil : byName.values.sorted { $0.tokens > $1.tokens })
    }
}

struct ModelTokens: Codable, Equatable, Identifiable {
    var model: String
    var tokens: Int
    /// Nil when the model has no listed price.
    var usd: Double?

    var id: String { model }
}

struct ProviderDetail: Codable, Equatable, Identifiable {
    var label: String         // "Extra usage"
    var value: String         // "Off · $0.00 of $76.26 this month"

    var id: String { label }
}

struct UsageBreakdown: Codable, Equatable {
    var title: String         // "Weekly usage by product"
    var window: String?       // window id the split applies to, e.g. "weekly"
    var asOf: Date?
    var rows: [BreakdownRow]
}

struct BreakdownRow: Codable, Equatable, Identifiable {
    var key: String           // "claude_code"
    var label: String         // "Claude Code"
    var percent: Double       // share of the window's usage, 0...100

    var id: String { key }
}

struct UsageWindow: Codable, Equatable, Identifiable {
    var id: String            // "five_hour" | "weekly" | "monthly" | "weekly_fable" | "weekly_opus" | ...
    var kind: String          // "session" | "weekly" | "monthly" | "model"
    var label: String         // "5-hour" | "Weekly" | "Monthly" | "Fable"
    var percent: Double       // 0...100, as reported at fetch time
    var resetsAt: Date?
    var windowSeconds: Int?

    /// How the window's own words name its period. `daily_*`, `monthly_*` and
    /// `weekly_*` are per-model windows ("Fable weekly"); a `window_<seconds>`
    /// one has no name, and its label already carries the length ("Spark 3-day").
    /// Nil for `window_*`. Anything else is read as weekly, as it always was.
    var periodWord: String? {
        if id.hasPrefix("daily_") { return "daily" }
        if id.hasPrefix("monthly_") { return "monthly" }
        if id.hasPrefix("window_") { return nil }
        return "weekly"
    }

    /// The row and sheet title: "Current session", "Weekly limit", "Fable weekly",
    /// "Gemini 2.5 Pro daily", or a window the companion named by length, "3-day limit".
    /// `providerID` matters for `daily`: OpenRouter's and Gemini's reads "Free requests
    /// today", Codex's is a plain daily limit.
    func displayTitle(providerID: String? = nil) -> String {
        switch id {
        case WindowSlot.fiveHour.windowID: return "Current session"
        case WindowSlot.weekly.windowID: return "Weekly limit"
        case WindowSlot.monthly.windowID: return "Monthly limit"
        case WindowSlot.daily.windowID:
            return providerID == ProviderID.openai.rawValue ? "Daily limit" : "Free requests today"
        case "key_limit": return "Key credit limit"
        default:
            if id.hasPrefix("five_hour_") { return "\(label) session" }
            if kind == "model" || id.hasPrefix("weekly_") {
                guard let period = periodWord else { return label }
                return "\(label) \(period)"
            }
            if id.hasPrefix("window_"), !label.isEmpty { return "\(label) limit" }
            return label
        }
    }

    /// A window whose reset time has passed is back to 0% even if we
    /// haven't fetched since.
    func isReset(at date: Date = .now) -> Bool {
        guard let resetsAt else { return false }
        return resetsAt <= date
    }

    func effectivePercent(at date: Date = .now) -> Double {
        isReset(at: date) ? 0 : min(max(percent, 0), 100)
    }

    /// Like `effectivePercent` but not capped at 100, for readouts and graphs
    /// that show over-limit usage honestly.
    func reportedPercent(at date: Date = .now) -> Double {
        isReset(at: date) ? 0 : max(percent, 0)
    }

    /// When the current cycle began, if the window length is known.
    var windowStart: Date? {
        guard let resetsAt, let windowSeconds, windowSeconds > 0 else { return nil }
        return resetsAt.addingTimeInterval(-Double(windowSeconds))
    }

    /// Share of the window that has elapsed, 0...1: 2.5h into a 5h window
    /// is 0.5. Nil when the reset time or window length is unknown, or the
    /// window has already reset.
    func elapsedFraction(at date: Date = .now) -> Double? {
        guard let resetsAt, let windowSeconds, windowSeconds > 0, resetsAt > date else { return nil }
        let remaining = resetsAt.timeIntervalSince(date)
        return min(max(1 - remaining / Double(windowSeconds), 0), 1)
    }

    /// Fill (0...100) and marker (0...1) for a bar in the given mode. In
    /// `.remaining` the fill is what's left and the marker is the time left.
    func barValues(mode: BarMode, at date: Date = .now) -> (fill: Double, marker: Double?) {
        let used = effectivePercent(at: date)
        let elapsed = elapsedFraction(at: date)
        switch mode {
        case .used: return (used, elapsed)
        case .remaining: return (100 - used, elapsed.map { 1 - $0 })
        }
    }

    /// Usage minus even pace, in percentage points. Positive means usage is
    /// running ahead of time (on track to hit the limit before the reset).
    func paceDelta(at date: Date = .now) -> Double? {
        guard let elapsed = elapsedFraction(at: date) else { return nil }
        return effectivePercent(at: date) - elapsed * 100
    }
}

/// The limit windows the widgets and settings offer.
enum WindowSlot: String, CaseIterable, Codable, Identifiable {
    case fiveHour
    case weekly
    case fable
    case monthly
    case daily

    var id: String { rawValue }

    init?(windowID: String) {
        guard let slot = Self.allCases.first(where: { $0.windowID == windowID }) else { return nil }
        self = slot
    }

    var windowID: String {
        switch self {
        case .fiveHour: return "five_hour"
        case .weekly: return "weekly"
        case .fable: return "weekly_fable"
        case .monthly: return "monthly"
        case .daily: return "daily"
        }
    }

    var shortLabel: String {
        switch self {
        case .fiveHour: return "5h"
        case .weekly: return "Week"
        case .fable: return "Fable"
        case .monthly: return "Month"
        case .daily: return "Day"
        }
    }

    var longLabel: String {
        switch self {
        case .fiveHour: return "5-hour limit"
        case .weekly: return "Weekly limit"
        case .fable: return "Fable weekly"
        case .monthly: return "Monthly limit"
        case .daily: return "Daily limit"
        }
    }

    /// "5-hour reset", "Weekly reset", "Fable weekly reset", "Monthly reset", "Daily reset".
    var resetAlertTitle: String {
        switch self {
        case .fiveHour: return "5-hour reset"
        case .weekly: return "Weekly reset"
        case .fable: return "Fable weekly reset"
        case .monthly: return "Monthly reset"
        case .daily: return "Daily reset"
        }
    }

    /// The short name on a reset-alert chip.
    var chipTitle: String {
        switch self {
        case .fiveHour: return "5h"
        case .weekly: return "Weekly"
        case .fable: return "Fable"
        case .monthly: return "Monthly"
        case .daily: return "Daily"
        }
    }

    /// The window length it names, for finding the nearest live window. Nil for a per-model one.
    var nominalSeconds: Double? {
        switch self {
        case .fiveHour: return 5 * 3600
        case .daily: return 86_400
        case .weekly: return 7 * 86_400
        case .monthly: return 30 * 86_400
        case .fable: return nil
        }
    }
}

/// One reset-alert toggle in settings: a window id and how to name it. Stored
/// choices are window ids (`ProviderSettings.resetAlertWindows`), so a new
/// window length needs no migration.
struct ResetAlertOption: Equatable, Identifiable {
    var windowID: String
    /// "Weekly reset"
    var title: String
    /// "Weekly"
    var chip: String

    var id: String { windowID }

    init(windowID: String, title: String, chip: String) {
        self.windowID = windowID
        self.title = title
        self.chip = chip
    }

    init(slot: WindowSlot) {
        self.init(windowID: slot.windowID, title: slot.resetAlertTitle, chip: slot.chipTitle)
    }

    init(window: UsageWindow) {
        if let slot = WindowSlot(windowID: window.id) {
            self.init(slot: slot)
        } else {
            self.init(windowID: window.id, title: "\(window.label) reset", chip: window.label)
        }
    }
}

extension ProviderID {
    /// The reset-alert toggles to offer. Codex's window lengths change, so
    /// OpenAI's follow the windows the companion reports (shortest first,
    /// per-model ones left out), and fall back to `knownSlots` until it
    /// reports any. Every other provider offers `knownSlots`.
    func resetAlertOptions(in snapshot: UsageSnapshot?) -> [ResetAlertOption] {
        let fallback = knownSlots.map(ResetAlertOption.init(slot:))
        guard self == .openai, let snapshot else { return fallback }
        var seen = Set<String>()
        let live = snapshot.providers
            .filter { $0.id == rawValue }
            .flatMap(\.windows)
            .filter { $0.kind != "model" && seen.insert($0.id).inserted }
        guard !live.isEmpty else { return fallback }
        let ordered = live.enumerated().sorted {
            ($0.element.windowSeconds ?? .max, $0.offset) < ($1.element.windowSeconds ?? .max, $1.offset)
        }
        return ordered.map { ResetAlertOption(window: $0.element) }
    }

    /// The limits a "Usage Limit" widget can be set to. Codex's windows come and go,
    /// so any of its four named lengths is accepted (and shows the nearest live
    /// window, see `ProviderUsage.widgetWindow(for:)`).
    var widgetSlots: [WindowSlot] {
        self == .openai ? [.fiveHour, .weekly, .daily, .monthly] : knownSlots
    }
}

/// Response of `GET /v1/history`: usage samples the companion recorded for
/// each window's current cycle, oldest first.
struct UsageHistory: Codable, Equatable {
    var generatedAt: Date
    var series: [UsageSeries]
    /// The series of a provider's further accounts. Companion 2.5.47+; `series` has the primary one's.
    var accountSeries: [UsageSeries]? = nil

    /// The series of one provider entry of the snapshot this history came with. Never another account's.
    func series(for provider: ProviderUsage) -> [UsageSeries] {
        (series + (accountSeries ?? [])).filter { item in
            guard item.provider == provider.id else { return false }
            // An older companion has one account and doesn't name it.
            guard let account = item.account else { return true }
            return ProviderUsage.normalized(account) == ProviderUsage.normalized(provider.reportedAccount ?? provider.account)
        }
    }

    func series(provider: String, window: String) -> UsageSeries? {
        series.first { $0.provider == provider && $0.window == window }
    }
}

struct UsageSeries: Codable, Equatable {
    var provider: String
    var window: String
    var resetsAt: Date?
    var windowSeconds: Int?
    /// `[epochSeconds, percentUsed]` pairs, oldest first.
    var points: [[Double]]
    var prediction: UsagePredictionData?
    var account: String? = nil

    var samples: [UsageSample] {
        points.compactMap { pair in
            guard pair.count >= 2 else { return nil }
            return UsageSample(date: Date(timeIntervalSince1970: pair[0]), percent: pair[1])
        }
    }
}

struct UsagePredictionData: Codable, Equatable {
    var current: Double
    var ratePerHour: Double
    var projectedAtReset: Double
    var runsOutAt: Date?
    var basis: String
    var trendMinutes: Double
    /// Set when the provider refilled the allowance before the reset time
    /// (companion 2.5.31 and later): the rate counts from here.
    var cycleStartedAt: Date? = nil
}

struct UsageSample: Equatable, Identifiable {
    var date: Date
    var percent: Double

    var id: Date { date }
}

extension JSONDecoder {
    /// Accepts ISO-8601 with or without fractional seconds.
    static let usage: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            if let date = ISO8601Parsing.parse(raw) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Bad date: \(raw)")
        }
        return decoder
    }()
}

extension JSONEncoder {
    static let usage: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
}

enum ISO8601Parsing {
    static func parse(_ raw: String) -> Date? {
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: raw) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: raw)
    }
}
