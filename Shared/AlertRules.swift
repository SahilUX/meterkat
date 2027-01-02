import Foundation

/// A limit alert already delivered: an entry in `SharedStore.firedThresholds`. While it is live, the
/// window doesn't alert again and its warning stays on screen.
struct FiredLimit: Hashable {
    var alertID: String
    var windowID: String
    /// The cycle's reset time in Unix seconds, or 0 when unknown.
    var epoch: Int
    var threshold: Int
    /// The computer whose reading raised or last confirmed it. Nil in entries from 2.11.0 and earlier.
    var computer: UUID? = nil
    /// When the newest reading behind it was fetched, in Unix seconds. Only a newer one can end it early.
    var asOf: Int? = nil

    var key: String {
        "\(alertID)|\(windowID)|\(epoch)|\(threshold)|\(computer?.uuidString ?? "")|\(asOf.map(String.init) ?? "")"
    }

    var providerID: String { AlertRules.providerID(ofAlertID: alertID) }

    /// Raised without an account, so only its computer tells it from another computer's.
    var hasUnknownAccount: Bool { alertID == ProviderUsage.unknownAlertID(providerID: providerID) }

    func isSameCycle(as epoch: Int) -> Bool {
        self.epoch == 0 || epoch == 0 || abs(self.epoch - epoch) <= AlertRules.cycleTolerance
    }
}

extension FiredLimit {
    /// Keys from 2.11.0 and earlier have the first four parts.
    init?(_ key: String) {
        let parts = key.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4 || parts.count == 6, let epoch = Int(parts[2]), let threshold = Int(parts[3]) else { return nil }
        self.init(alertID: parts[0], windowID: parts[1], epoch: epoch, threshold: threshold,
                  computer: parts.count == 6 ? UUID(uuidString: parts[4]) : nil, asOf: parts.count == 6 ? Int(parts[5]) : nil)
    }
}

/// A limit warning that is on screen, as read back from its delivered notification.
struct LimitWarning: Equatable {
    static let identifierPrefix = "threshold."

    var identifier: String
    var alertID: String
    var windowID: String
    /// When the window it warns about resets, in Unix seconds. Nil when unknown.
    var cycle: Double? = nil
    var computer: UUID? = nil
    var date: Date

    /// The window named by an identifier from 2.11.0, which ends with the threshold.
    static func windowID(inOldIdentifier identifier: String, alertID: String) -> String {
        identifier.dropFirst("\(identifierPrefix)\(alertID).".count).split(separator: ".").dropLast().joined(separator: ".")
    }

    func isAbout(_ limit: FiredLimit) -> Bool {
        alertID == limit.alertID && windowID == limit.windowID
            && (!limit.hasUnknownAccount || computer == nil || limit.computer == nil || computer == limit.computer)
    }
}

/// Which alerts to post, keep and clear. No system calls, so SharedTests can check it. Android's
/// `AlertRules` follows the same rules.
///
/// Each delivered alert has a `FiredLimit`. It ends with its cycle, or early when a newer reading of the
/// same account or computer is clearly below the threshold. A warning stays while it has a live entry.
enum AlertRules {
    /// Reset times jitter between fetches. Within this many seconds they are the same cycle.
    static let cycleTolerance = 300
    /// Usage must fall this many points below the threshold to count as a refill. A smaller dip
    /// keeps the warning, so usage hovering around the threshold doesn't alert again.
    static let refillMargin: Double = 5
    /// The end of a warning without a usable reset time, and of an entry no reading has confirmed since.
    static let maximumAge = 31 * 86_400

    static func alertingProviders(_ snapshot: UsageSnapshot, settings: UsageSettings) -> [(ProviderUsage, ProviderSettings)] {
        settings.displayed(snapshot).providers.compactMap { provider in
            guard provider.isOK, !provider.isStale, settings.isEnabled(provider.id), provider.providerID != nil else { return nil }
            return (provider, settings.alerts(for: provider))
        }
    }

    // MARK: Fired limits

    /// The entries whose time isn't up.
    static func live(_ fired: Set<String>, at now: Date) -> Set<FiredLimit> {
        Set(fired.compactMap(FiredLimit.init).filter { limit in
            let end = limit.epoch == 0 ? nil : limit.epoch + cycleTolerance
            let unconfirmed = limit.asOf.map { $0 + maximumAge }
            return [end, unconfirmed].allSatisfy { $0.map { Double($0) > now.timeIntervalSince1970 } ?? true }
        })
    }

    /// The live entries after a refresh. `computers` are the ids of the paired computers.
    static func updated(_ limits: Set<FiredLimit>, snapshot: UsageSnapshot, settings: UsageSettings,
                        computers: Set<UUID>, now: Date) -> Set<FiredLimit> {
        if computers.isEmpty { return [] }
        let kept = limits.flatMap { limit -> [FiredLimit] in
            guard let computer = limit.computer, !computers.contains(computer),
                  limit.hasUnknownAccount || !snapshot.providers.contains(where: { $0.limitAlertID == limit.alertID })
            else { return [limit] }
            return handedOver(limit, snapshot: snapshot, settings: settings, computers: computers, now: now)
        }
        return Set(kept.compactMap { limit in
            var limit = limit
            for provider in snapshot.providers where provider.id == limit.providerID && (provider.isOK || provider.isNoPlan) && !provider.isStale {
                let fetched = asOf(provider, now: now)
                guard fetched > limit.asOf ?? .min else { continue }
                let setting = provider.providerID == nil ? 100 : settings.alerts(for: provider).limitThreshold
                // The lower of the two, so moving the slider up and back doesn't lose the warning.
                let refillLine = min(Double(limit.threshold), setting) - refillMargin
                let window = provider.windows.first { $0.id == limit.windowID }
                // Missing from one reading or past its reset time, a window says nothing about this cycle.
                if !provider.isNoPlan, window?.isReset(at: now) ?? true { continue }
                let refilled = provider.isNoPlan || (window?.effectivePercent(at: now) ?? 0) <= refillLine
                guard speaks(provider, for: limit, computers: computers, refilled: refilled) else { continue }
                if refilled { return nil }
                limit.asOf = fetched
                limit.computer = provider.sourceClientID
                if limit.epoch == 0 { limit.epoch = window.map(epoch) ?? 0 }
            }
            return limit
        })
    }

    /// A removed computer's entry, passed to the computers that stayed silent because of it, so they
    /// don't alert now.
    private static func handedOver(_ limit: FiredLimit, snapshot: UsageSnapshot, settings: UsageSettings,
                                   computers: Set<UUID>, now: Date) -> [FiredLimit] {
        snapshot.providers.filter { $0.sourceClientID.map(computers.contains) ?? false }
            .flatMap { overLimit($0, settings: settings, now: now) }
            .filter { covers(limit, $0.fired) }
            .map {
                var heir = limit
                heir.alertID = $0.fired.alertID
                heir.computer = $0.fired.computer
                return heir
            }
    }

    /// Whether a reading is about the same usage as the limit: the same known account, or the same
    /// computer when the limit was raised without an account.
    private static func speaks(_ provider: ProviderUsage, for limit: FiredLimit, computers: Set<UUID>, refilled: Bool) -> Bool {
        guard limit.hasUnknownAccount else { return provider.limitAlertID == limit.alertID }
        if let computer = limit.computer { return computer == provider.sourceClientID }
        // From 2.11.0: any computer may claim it, but with several, low usage may be another one's.
        return provider.limitAlertID == limit.alertID && (computers.count == 1 || !refilled)
    }

    private static func asOf(_ provider: ProviderUsage, now: Date) -> Int {
        // A computer's clock may be wrong. Ahead, it mustn't make later readings look old. Far behind,
        // it mustn't make a new entry look a month old. Anything less may be the reading's real age: after
        // a long sleep the companion first answers with its last reading, days old and not marked stale.
        guard let fetched = provider.fetchedAt, fetched < now,
              now.timeIntervalSince(fetched) < Double(maximumAge - 86_400) else {
            return SafeNumber.int(now.timeIntervalSince1970)
        }
        return SafeNumber.int(fetched.timeIntervalSince1970)
    }

    private static func epoch(_ window: UsageWindow) -> Int { SafeNumber.int(window.resetsAt?.timeIntervalSince1970 ?? 0) }

    // MARK: Warnings

    /// The alerts an account has now, or nil when it or its provider is off. `isIt` finds the account in
    /// the snapshot. While it is missing there, the settings saved under `alertID` count.
    private static func activeAlerts(_ alertID: String, snapshot: UsageSnapshot, settings: UsageSettings,
                                     where isIt: (ProviderUsage) -> Bool) -> ProviderSettings? {
        guard let id = ProviderID(rawValue: providerID(ofAlertID: alertID)), settings.isEnabled(id.rawValue) else { return nil }
        if let shown = settings.displayed(snapshot).providers.first(where: isIt) { return settings.alerts(for: shown) }
        if snapshot.providers.contains(where: { $0.status != "not_signed_in" && isIt($0) }) { return nil }
        let savedID = alertID == ProviderUsage.namelessAlertID(providerID: id.rawValue)
            ? ProviderUsage.unknownAlertID(providerID: id.rawValue) : alertID
        let account = settings.accounts.first { ProviderUsage.alertID(providerID: id.rawValue, identityKey: $0.key) == savedID }?.value
        return account?.shown == false ? nil : account?.alerts ?? settings[id]
    }

    static func providerID(ofAlertID alertID: String) -> String { alertID.lastIndex(of: "_").map { String(alertID[..<$0]) } ?? alertID }

    static func keeps(_ warning: LimitWarning, live limits: Set<FiredLimit>, snapshot: UsageSnapshot, settings: UsageSettings,
                      now: Date) -> Bool {
        let time = now.timeIntervalSince1970
        guard let limit = limits.first(where: warning.isAbout) else { return false }
        let alerts = activeAlerts(limit.alertID, snapshot: snapshot, settings: settings) {
            $0.limitAlertID == limit.alertID && (!limit.hasUnknownAccount || limit.computer == nil || $0.sourceClientID == limit.computer)
        }
        return alerts?.limitAlerts == true
            && warning.date.timeIntervalSince1970 + Double(maximumAge) > time
            && warning.cycle.map { $0 + Double(cycleTolerance) > time } ?? true
    }

    struct DueLimit {
        var provider: ProviderUsage
        var window: UsageWindow
        var percent: Double
        var fired: FiredLimit

        var identifier: String {
            let computer = fired.hasUnknownAccount ? fired.computer.map { "@\($0.uuidString)" } ?? "" : ""
            return "\(LimitWarning.identifierPrefix)\(fired.alertID).\(fired.windowID)\(computer)"
        }
    }

    static func dueLimits(_ snapshot: UsageSnapshot, settings: UsageSettings, live limits: Set<FiredLimit>, now: Date) -> [DueLimit] {
        let over = alertingProviders(snapshot, settings: settings).filter { $0.1.limitAlerts }
            .flatMap { overLimit($0.0, settings: settings, now: now) }
        var covering = limits
        // Known accounts first: an unknown one may be any of them, so it mustn't silence two.
        return (over.filter { !$0.fired.hasUnknownAccount } + over.filter(\.fired.hasUnknownAccount)).filter { due in
            guard !covering.contains(where: { covers($0, due.fired) }) else { return false }
            covering.insert(due.fired)
            return true
        }
    }

    /// The provider's windows at or over its threshold, whether or not an alert covers them.
    private static func overLimit(_ provider: ProviderUsage, settings: UsageSettings, now: Date) -> [DueLimit] {
        guard provider.providerID != nil else { return [] }
        let threshold = settings.alerts(for: provider).limitThreshold
        return provider.windows.compactMap { window in
            let percent = window.effectivePercent(at: now)
            guard percent >= threshold else { return nil }
            return DueLimit(provider: provider, window: window, percent: percent,
                            fired: FiredLimit(alertID: provider.limitAlertID, windowID: window.id, epoch: epoch(window),
                                              threshold: Int(threshold), computer: provider.sourceClientID,
                                              asOf: asOf(provider, now: now)))
        }
    }

    /// Whether a delivered alert already told the user about `due`. A higher threshold covers a lower
    /// one, so lowering the slider doesn't alert again.
    private static func covers(_ limit: FiredLimit, _ due: FiredLimit) -> Bool {
        guard limit.providerID == due.providerID, limit.windowID == due.windowID,
              limit.threshold >= due.threshold, limit.isSameCycle(as: due.epoch) else { return false }
        let sameComputer = limit.computer != nil && limit.computer == due.computer
        // One computer that lost or found its account between two readings.
        if sameComputer, limit.hasUnknownAccount || due.hasUnknownAccount { return true }
        if limit.alertID == due.alertID, !limit.hasUnknownAccount || limit.computer == nil { return true }
        // Without an account, a matching reset time on another computer most likely means the same login.
        return (limit.hasUnknownAccount || due.hasUnknownAccount) && limit.epoch != 0 && due.epoch != 0
    }

    // MARK: Reset reminders

    struct ResetReminder: Equatable {
        var identifier: String
        var identityKey: String
        var date: Date
    }

    /// Identifiers of delivered reminders older than another one for the same account. `presenting`
    /// is the reminder being shown now, which may not be in the delivered list yet, or may still be
    /// there as an earlier reminder with the same identifier.
    static func supersededReminders(_ delivered: [ResetReminder], presenting: ResetReminder? = nil) -> [String] {
        let reminders = delivered.filter { $0.identifier != presenting?.identifier } + (presenting.map { [$0] } ?? [])
        let newest = Dictionary(reminders.map { ($0.identityKey, $0.date) }, uniquingKeysWith: max)
        return reminders.filter { reminder in
            newest[reminder.identityKey].map { reminder.date < $0 } == true
        }.map(\.identifier)
    }

    /// Whether the account with this `alertID` still wants a reminder when `windowID` resets.
    static func wantsReminder(alertID: String, windowID: String, snapshot: UsageSnapshot, settings: UsageSettings) -> Bool {
        activeAlerts(alertID, snapshot: snapshot, settings: settings) { $0.alertID == alertID }?.announcesReset(of: windowID) == true
    }

    /// Whether a scheduled reminder that this refresh didn't renew should stay, because its account
    /// may only be missing from a failed reading. `computer` is nil on reminders from 2.11.0.
    static func keepsReminder(alertID: String, computer: UUID?, snapshot: UsageSnapshot, computers: Set<UUID>) -> Bool {
        if let provider = snapshot.providers.first(where: { $0.alertID == alertID }) { return !provider.isOK || provider.isStale }
        let id = alertID.lastIndex(of: "_").map { String(alertID[..<$0]) }
        if let computer {
            // One computer that lost or found its account has this reset scheduled under the other name.
            let isRenamed = snapshot.providers.contains {
                let unknown = ProviderUsage.unknownAlertID(providerID: $0.id)
                return $0.id == id && $0.sourceClientID == computer && $0.isOK && !$0.isStale
                    && (alertID == unknown) != ($0.limitAlertID == unknown)
            }
            return computers.contains(computer) && !isRenamed
        }
        return snapshot.providers.contains {
            $0.id == id && (!$0.isOK || $0.isStale || $0.limitAlertID == ProviderUsage.unknownAlertID(providerID: $0.id))
        }
    }
}
