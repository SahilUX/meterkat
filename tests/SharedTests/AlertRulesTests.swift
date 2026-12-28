import XCTest

final class AlertRulesTests: XCTestCase {
    private let now = referenceNow
    private let computer = UUID()
    private var reset: Date { now.addingTimeInterval(3 * 86_400) }

    private func snapshot(_ providers: ProviderUsage...) -> UsageSnapshot {
        UsageSnapshot(generatedAt: now, host: nil, companionVersion: nil, providers: providers)
    }

    private func claude(_ percent: Double, account: String? = "user@example.com", resetsAt: Date?,
                        status: String = "ok", stale: Bool? = nil) -> ProviderUsage {
        provider(account: account, status: status, windows: [weekly(percent, resetsAt: resetsAt)], stale: stale)
    }

    private func weekly(_ percent: Double, resetsAt: Date?) -> UsageWindow {
        window(id: "weekly", kind: "weekly", label: "Weekly", percent: percent, resetsAt: resetsAt, windowSeconds: 604_800)
    }

    private func warning(account: String = "user@example.com", windowID: String = "weekly", cycle: Date?,
                         computer: UUID?) -> LimitWarning {
        LimitWarning(identifier: "threshold.x", identityKey: "claude|\(account)", windowID: windowID,
                     cycle: cycle?.timeIntervalSince1970, computer: computer, fired: [])
    }

    private func verdict(_ warning: LimitWarning, _ snapshot: UsageSnapshot, settings: UsageSettings = UsageSettings(),
                         computers: Set<UUID>? = nil, at date: Date? = nil) -> AlertRules.Verdict {
        AlertRules.verdict(for: warning, snapshot: snapshot, settings: settings,
                           computers: computers ?? [computer], now: date ?? now)
    }

    /// One refresh as `NotificationManager.process` runs it. Returns how many alerts it posts.
    private func pass(_ snapshot: UsageSnapshot, fired: inout Set<String>, settings: UsageSettings = UsageSettings()) -> Int {
        fired = AlertRules.remainingFired(fired, forgetting: [], snapshot: snapshot, settings: settings, now: now)
        let due = AlertRules.dueLimits(snapshot, settings: settings, fired: fired, now: now)
        fired.formUnion(due.map(\.fired.key))
        return due.count
    }

    // MARK: Missing accounts

    func testAFailedProviderWithoutAnAccountKeepsTheWarningUntilItsCycleEnds() {
        let posted = warning(cycle: reset, computer: computer)
        for status in ["error", "not_signed_in"] {
            let failed = snapshot(provider(account: nil, status: status))
            XCTAssertEqual(verdict(posted, failed), .keep)
            XCTAssertEqual(verdict(posted, failed, at: reset), .clear)
        }
        XCTAssertEqual(verdict(posted, snapshot(claude(90, account: nil, resetsAt: reset))), .keep)
        XCTAssertEqual(verdict(posted, snapshot(claude(10, account: "other@example.com", resetsAt: reset, stale: true))), .keep)
    }

    func testAFailedOrStaleReadingOfTheAccountKeepsTheWarning() {
        let posted = warning(cycle: reset, computer: computer)
        XCTAssertEqual(verdict(posted, snapshot(claude(0, resetsAt: reset, status: "error"))), .keep)
        XCTAssertEqual(verdict(posted, snapshot(claude(0, resetsAt: reset, stale: true))), .keep)
    }

    /// Two computers, two accounts: when one computer fails without an account, `ClientMerge` gives it
    /// the other's, so only the healthy account is left in the snapshot.
    func testAFailedAccountHiddenByAnotherOneKeepsItsWarning() {
        let merged = snapshot(claude(10, account: "other@example.com", resetsAt: reset))
        XCTAssertEqual(verdict(warning(cycle: reset, computer: computer), merged), .keep)
        XCTAssertEqual(verdict(warning(cycle: reset, computer: nil), merged), .keep)
        XCTAssertEqual(verdict(warning(cycle: reset, computer: computer), snapshot()), .keep)
    }

    func testARemovedComputerClearsTheWarning() {
        let posted = warning(cycle: reset, computer: computer)
        let other = snapshot(provider(account: nil, status: "not_signed_in"))
        XCTAssertEqual(verdict(posted, other, computers: [UUID()]), .clearAndForget)
        XCTAssertEqual(verdict(warning(cycle: reset, computer: nil), other, computers: []), .clearAndForget)
        // Another computer still reports the account.
        XCTAssertEqual(verdict(posted, snapshot(claude(90, resetsAt: reset)), computers: [UUID()]), .keep)
    }

    func testTurningOffTheProviderOrItsAlertsClearsTheWarning() {
        let posted = warning(cycle: reset, computer: computer)
        var disabled = UsageSettings(), silent = UsageSettings()
        disabled[.claude].enabled = false
        silent[.claude].limitAlerts = false
        for reading in [snapshot(claude(90, resetsAt: reset)), snapshot(provider(account: nil, status: "error"))] {
            XCTAssertEqual(verdict(posted, reading, settings: disabled), .clear)
            XCTAssertEqual(verdict(posted, reading, settings: silent), .clear)
        }
    }

    func testAMissingAccountWithoutAResetTimeGoesOnceTheProviderIsReadAgain() {
        let posted = warning(cycle: nil, computer: computer)
        XCTAssertEqual(verdict(posted, snapshot(provider(account: nil, status: "error"))), .keep)
        XCTAssertEqual(verdict(posted, snapshot(claude(10, account: "other@example.com", resetsAt: reset))), .clearAndForget)
        XCTAssertEqual(verdict(warning(account: "unknown", cycle: reset, computer: computer),
                               snapshot(claude(90, resetsAt: reset))), .clearAndForget)
    }

    // MARK: Readings

    func testA5HourResetKeepsTheWeeklyWarningAndAccountsStaySeparate() {
        let session = now.addingTimeInterval(18_000)
        let reading = snapshot(
            provider(windows: [window(percent: 2, resetsAt: session), weekly(90, resetsAt: reset)]),
            claude(10, account: "other@example.com", resetsAt: reset))
        XCTAssertEqual(verdict(warning(cycle: reset, computer: computer), reading), .keep)
        XCTAssertEqual(verdict(warning(account: "other@example.com", cycle: reset, computer: computer), reading), .clear)
        XCTAssertEqual(verdict(warning(windowID: "five_hour", cycle: now, computer: computer), reading), .clear)
        XCTAssertEqual(verdict(warning(windowID: "gone", cycle: reset, computer: computer), reading), .keep)
    }

    func testAnotherCycleClearsTheWarning() {
        let posted = warning(cycle: reset, computer: computer)
        XCTAssertEqual(verdict(posted, snapshot(claude(90, resetsAt: reset.addingTimeInterval(300)))), .keep)
        XCTAssertEqual(verdict(posted, snapshot(claude(90, resetsAt: reset.addingTimeInterval(301)))), .clear)
    }

    func testARefillClearsTheWarningAndAlertsAgainButASmallDipDoesNot() {
        for cycle in [reset, nil] {
            let posted = warning(cycle: cycle, computer: computer)
            var fired = Set<String>()
            XCTAssertEqual(pass(snapshot(claude(80, resetsAt: cycle)), fired: &fired), 1)
            let dip = snapshot(claude(75.1, resetsAt: cycle))
            XCTAssertEqual(verdict(posted, dip), .keep)
            XCTAssertEqual(pass(dip, fired: &fired), 0)
            XCTAssertEqual(pass(snapshot(claude(81, resetsAt: cycle)), fired: &fired), 0)
            let refill = snapshot(claude(75, resetsAt: cycle))
            XCTAssertEqual(verdict(posted, refill), .clear)
            XCTAssertEqual(pass(refill, fired: &fired), 0)
            XCTAssertEqual(pass(snapshot(claude(81, resetsAt: cycle)), fired: &fired), 1)
        }
    }

    func testOnlyATrustworthyRefillForgetsTheAlert() {
        var fired = Set<String>()
        XCTAssertEqual(pass(snapshot(claude(90, resetsAt: reset)), fired: &fired), 1)
        XCTAssertEqual(pass(snapshot(claude(0, resetsAt: reset, stale: true)), fired: &fired), 0)
        XCTAssertEqual(pass(snapshot(claude(0, resetsAt: reset, status: "error")), fired: &fired), 0)
        XCTAssertEqual(pass(snapshot(claude(0, account: "other@example.com", resetsAt: reset)), fired: &fired), 0)
        XCTAssertEqual(pass(snapshot(claude(90, resetsAt: reset)), fired: &fired), 0)
    }

    func testMovingTheThresholdNeverAlertsOnFallingUsage() {
        var high = UsageSettings()
        high[.claude].limitThreshold = 95
        var fired = Set<String>()
        XCTAssertEqual(pass(snapshot(claude(96, resetsAt: reset)), fired: &fired, settings: high), 1)
        XCTAssertEqual(pass(snapshot(claude(88, resetsAt: reset)), fired: &fired), 0)

        fired = []
        XCTAssertEqual(pass(snapshot(claude(85, resetsAt: reset)), fired: &fired), 1)
        XCTAssertEqual(pass(snapshot(claude(85, resetsAt: reset)), fired: &fired, settings: high), 0)
        XCTAssertEqual(pass(snapshot(claude(85, resetsAt: reset)), fired: &fired), 0)
    }

    func testForgettingAWarningKeepsOtherAccountsAndWindows() {
        let gone = warning(cycle: reset, computer: computer)
        let epoch = Int(reset.timeIntervalSince1970)
        let mine = FiredLimit(alertID: gone.alertID, windowID: "weekly", epoch: epoch, threshold: 80).key
        let session = FiredLimit(alertID: gone.alertID, windowID: "five_hour", epoch: epoch, threshold: 80).key
        let other = FiredLimit(alertID: claude(0, account: "other@example.com", resetsAt: nil).alertID,
                               windowID: "weekly", epoch: epoch, threshold: 80).key
        let left = AlertRules.remainingFired([mine, session, other], forgetting: [gone], snapshot: snapshot(),
                                             settings: UsageSettings(), now: now)
        XCTAssertEqual(left, [session, other])
    }

    // MARK: Drift

    func testSmallDriftsOfTheResetTimeDoNotChain() {
        var fired = Set<String>()
        XCTAssertEqual(pass(snapshot(claude(90, resetsAt: reset)), fired: &fired), 1)
        for drift in [100.0, 200, 300] {
            XCTAssertEqual(pass(snapshot(claude(90, resetsAt: reset.addingTimeInterval(drift))), fired: &fired), 0)
            XCTAssertEqual(fired.count, 1)
        }
        // The posted warning is cleared as another cycle here, so a new one has to replace it.
        let moved = snapshot(claude(90, resetsAt: reset.addingTimeInterval(400)))
        XCTAssertEqual(verdict(warning(cycle: reset, computer: computer), moved), .clear)
        XCTAssertEqual(pass(moved, fired: &fired), 1)
    }

    // MARK: Alerts from 2.11.0

    func testAWarningFrom2_11_0ReadsItsWindowAndCycleFromTheHistory() {
        let usage = claude(90, resetsAt: reset)
        let epoch = Int(reset.timeIntervalSince1970)
        func old(_ fired: Set<String>) -> LimitWarning {
            LimitWarning(identifier: "threshold.\(usage.alertID).weekly.80", identityKey: usage.identityKey,
                         windowID: nil, cycle: nil, computer: nil, fired: fired)
        }
        let history: Set<String> = ["\(usage.alertID)|weekly|\(epoch - 200)|80", "\(usage.alertID)|weekly|\(epoch)|80",
                                    "\(usage.alertID)|five_hour|\(epoch + 900)|80", "\(usage.alertID)|weekly|\(epoch + 900)|90"]
        XCTAssertEqual(old(history).windowID, "weekly")
        XCTAssertEqual(old(history).cycle, reset.timeIntervalSince1970)
        XCTAssertEqual(verdict(old(history), snapshot(provider(account: nil, status: "error"))), .keep)
        XCTAssertEqual(verdict(old(history), snapshot(provider(account: nil, status: "error")), at: reset), .clear)
        XCTAssertEqual(verdict(old(history), snapshot(usage)), .keep)
        // 2.11.0 dropped the key when the cycle ended but left the warning.
        XCTAssertTrue(old([]).isOver(at: now))
        let noReset = old(["\(usage.alertID)|weekly|0|80"])
        XCTAssertNil(noReset.cycle)
        XCTAssertFalse(noReset.isOver(at: now))
    }

    // MARK: Reset reminders

    func testOnlyEarlierRemindersOfTheSameAccountAreSuperseded() {
        func reminder(_ id: String, _ offset: Double, account: String = "claude|a") -> AlertRules.ResetReminder {
            .init(identifier: id, identityKey: account, date: now.addingTimeInterval(offset))
        }
        let first = reminder("reset.five_hour", 0), second = reminder("reset.weekly", 1)
        // Each of two reminders firing together runs its own clean-up. One must survive both.
        XCTAssertEqual(AlertRules.supersededReminders([first, second], presenting: first), [first.identifier])
        XCTAssertEqual(AlertRules.supersededReminders([first, second], presenting: second), [first.identifier])
        let tie = reminder("reset.weekly", 0)
        XCTAssertEqual(AlertRules.supersededReminders([first, tie], presenting: first), [])
        XCTAssertEqual(AlertRules.supersededReminders([first, tie], presenting: tie), [])
        // Not in the delivered list yet.
        XCTAssertEqual(AlertRules.supersededReminders([first], presenting: second), [first.identifier])
        XCTAssertEqual(AlertRules.supersededReminders([first, reminder("reset.other", 5, account: "claude|b")]), [])
        // The list still holds last cycle's reminder under the identifier being shown.
        XCTAssertEqual(AlertRules.supersededReminders([first, reminder("reset.weekly", -9)], presenting: second), [first.identifier])
        XCTAssertEqual(AlertRules.supersededReminders([reminder("reset.weekly", -9)], presenting: second), [])
    }
}
