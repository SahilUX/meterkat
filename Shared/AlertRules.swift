import Foundation

/// A limit warning that is on screen, as read back from its delivered notification.
struct LimitWarning: Equatable {
    static let identifierPrefix = "threshold."

    var identifier: String
    /// The provider's `identityKey` when the warning was posted.
    var identityKey: String
    var windowID: String
    /// When the window it warns about resets, in Unix seconds. Nil when unknown.
    var cycle: Double?
    /// The computer that reported the usage. Nil on warnings posted by 2.11.0 and earlier.
    var computer: UUID?
    /// Posted by 2.11.0 or earlier, and its fired key was pruned, which happens once its cycle ended.
    var lostItsCycle = false

    var providerID: String { String(identityKey.prefix { $0 != "|" }) }
    var alertID: String { ProviderUsage.alertID(providerID: providerID, identityKey: identityKey) }

    /// 2.11.0 stored neither the window nor the cycle in the notification. Its identifier names the
    /// window, and `fired` has a key for the cycle.
    init(identifier: String, identityKey: String, windowID: String?, cycle: Double?, computer: UUID?, fired: Set<String>) {
        self.identifier = identifier
        self.identityKey = identityKey
        self.cycle = cycle
        self.computer = computer
        if let windowID {
            self.windowID = windowID
            return
        }
        self.windowID = ""
        let parts = identifier.dropFirst("\(Self.identifierPrefix)\(alertID).".count).split(separator: ".")
        self.windowID = parts.dropLast().joined(separator: ".")
        let epochs = fired.compactMap(FiredLimit.init).filter {
            $0.alertID == alertID && $0.windowID == self.windowID && String($0.threshold) == parts.last.map(String.init)
        }.map(\.epoch)
        lostItsCycle = epochs.isEmpty
        // 2.11.0 added a key on every refresh, so the newest one is the latest reset time it saw.
        self.cycle = epochs.filter { $0 > 0 }.max().map(Double.init)
    }

    func isOver(at now: Date) -> Bool {
        lostItsCycle || cycle.map { $0 <= now.timeIntervalSince1970 } == true
    }
}

/// A key in `SharedStore.firedThresholds`: a limit alert already delivered.
struct FiredLimit: Equatable {
    var alertID: String
    var windowID: String
    /// The cycle's reset time in Unix seconds, or 0 when the window has none.
    var epoch: Int
    var threshold: Int

    var key: String { "\(alertID)|\(windowID)|\(epoch)|\(threshold)" }

    init(alertID: String, windowID: String, epoch: Int, threshold: Int) {
        self.alertID = alertID
        self.windowID = windowID
        self.epoch = epoch
        self.threshold = threshold
    }

    init?(_ key: String) {
        let parts = key.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4, let epoch = Int(parts[2]), let threshold = Int(parts[3]) else { return nil }
        self.init(alertID: parts[0], windowID: parts[1], epoch: epoch, threshold: threshold)
    }

    /// An alert at this threshold or a higher one covers the cycle, so lowering the slider
    /// doesn't alert again.
    func covers(_ other: FiredLimit) -> Bool {
        alertID == other.alertID && windowID == other.windowID && threshold >= other.threshold
            && Double(abs(epoch - other.epoch)) <= AlertRules.cycleTolerance
    }
}

/// Which alerts to post, keep and clear. No system calls, so SharedTests can check it.
enum AlertRules {
    /// Reset times jitter between fetches. Within this many seconds they are the same cycle.
    static let cycleTolerance: Double = 300
    /// Usage must fall this many points below the threshold to count as a refill. A smaller dip
    /// keeps the warning, so usage hovering around the threshold doesn't alert again.
    static let refillMargin: Double = 5

    enum Verdict: Equatable {
        case keep
        case clear
        /// Clears it and lets the same cycle alert again if the account comes back over the limit.
        case clearAndForget
    }

    /// Enabled providers with a current reading, with their settings.
    static func alertingProviders(_ snapshot: UsageSnapshot, settings: UsageSettings) -> [(ProviderUsage, ProviderSettings)] {
        snapshot.providers.compactMap { provider in
            guard isCurrent(provider), settings.isEnabled(provider.id), let id = provider.providerID else { return nil }
            return (provider, settings[id])
        }
    }

    /// `computers` are the ids of the paired computers.
    static func verdict(for warning: LimitWarning, snapshot: UsageSnapshot, settings: UsageSettings,
                        computers: Set<UUID>, now: Date) -> Verdict {
        guard let id = ProviderID(rawValue: warning.providerID),
              settings.isEnabled(id.rawValue), settings[id].limitAlerts else { return .clear }
        if warning.isOver(at: now) { return .clear }
        guard let provider = snapshot.providers.first(where: { $0.identityKey == warning.identityKey }) else {
            return verdictForMissingAccount(warning, snapshot: snapshot, computers: computers)
        }
        guard isCurrent(provider) else { return .keep }
        guard let window = provider.windows.first(where: { $0.id == warning.windowID }) else {
            return warning.cycle == nil ? .clearAndForget : .keep
        }
        if window.isReset(at: now) { return .clear }
        if let cycle = warning.cycle, let reset = window.resetsAt,
           abs(cycle - reset.timeIntervalSince1970) > cycleTolerance { return .clear }
        return window.effectivePercent(at: now) <= settings[id].limitThreshold - refillMargin ? .clear : .keep
    }

    /// A missing account doesn't mean its limit reset: a provider that fails right after its companion
    /// restarts is reported without an account.
    private static func verdictForMissingAccount(_ warning: LimitWarning, snapshot: UsageSnapshot,
                                                 computers: Set<UUID>) -> Verdict {
        if computers.isEmpty { return .clearAndForget }
        if let computer = warning.computer, !computers.contains(computer) { return .clearAndForget }
        let mayBeTheAccount = snapshot.providers.contains {
            $0.id == warning.providerID && (!isCurrent($0) || $0.hasUnknownAccount)
        }
        if mayBeTheAccount { return .keep }
        // A warning without an account is superseded once the account is known, and one without a
        // reset time would otherwise stay forever.
        let isUnknown = warning.identityKey == ProviderUsage.unknownIdentityKey(providerID: warning.providerID)
        return warning.cycle == nil || isUnknown ? .clearAndForget : .keep
    }

    private static func isCurrent(_ provider: ProviderUsage) -> Bool { provider.isOK && !provider.isStale }

    /// The fired keys that still apply: without cycles that ended, warnings cleared with
    /// `clearAndForget`, and windows that refilled.
    static func remainingFired(_ fired: Set<String>, forgetting cleared: [LimitWarning], snapshot: UsageSnapshot,
                               settings: UsageSettings, now: Date) -> Set<String> {
        let readings = alertingProviders(snapshot, settings: settings)
        return fired.filter { key in
            guard let limit = FiredLimit(key),
                  limit.epoch == 0 || Double(limit.epoch) > now.timeIntervalSince1970,
                  !cleared.contains(where: { $0.alertID == limit.alertID && $0.windowID == limit.windowID })
            else { return false }
            guard let (provider, providerSettings) = readings.first(where: { $0.0.alertID == limit.alertID }),
                  let window = provider.windows.first(where: { $0.id == limit.windowID }),
                  !window.isReset(at: now) else { return true }
            // The lower of the two thresholds: a key for 95% still silences an 80% alert after the
            // slider moved down, so usage falling to 88% must not drop it.
            let threshold = min(Double(limit.threshold), providerSettings.limitThreshold)
            return window.effectivePercent(at: now) > threshold - refillMargin
        }
    }

    struct DueLimit {
        var provider: ProviderUsage
        var window: UsageWindow
        var percent: Double
        /// To store in the fired history once the alert is posted, and only then. Adding later
        /// reset times of the same cycle would let small drifts chain into another cycle.
        var fired: FiredLimit
    }

    static func dueLimits(_ snapshot: UsageSnapshot, settings: UsageSettings, fired: Set<String>, now: Date) -> [DueLimit] {
        let existing = fired.compactMap(FiredLimit.init)
        return alertingProviders(snapshot, settings: settings).filter { $0.1.limitAlerts }.flatMap { provider, providerSettings in
            provider.windows.compactMap { window -> DueLimit? in
                let percent = window.effectivePercent(at: now)
                guard percent >= providerSettings.limitThreshold else { return nil }
                let limit = FiredLimit(alertID: provider.alertID, windowID: window.id,
                                       epoch: SafeNumber.int(window.resetsAt?.timeIntervalSince1970 ?? 0),
                                       threshold: Int(providerSettings.limitThreshold))
                guard !existing.contains(where: { $0.covers(limit) }) else { return nil }
                return DueLimit(provider: provider, window: window, percent: percent, fired: limit)
            }
        }
    }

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
}
