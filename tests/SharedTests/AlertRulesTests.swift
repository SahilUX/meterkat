import XCTest

/// Android's `AlertScenarioTest` has the same scenarios under the same names.
final class AlertRulesTests: XCTestCase {
    private let a = AlertSimulation.a, b = AlertSimulation.b, c = AlertSimulation.c
    private let end = AlertSimulation.weekEnd
    private let day: Double = 86_400
    private let x = "x@example.com", y = "y@example.com"

    /// Refreshes and checks how many alerts sound and how many warnings are left.
    private func check(_ sim: inout AlertSimulation, at time: Double, sounds: Int, onScreen: Int, _ message: String = "",
                       line: UInt = #line) {
        XCTAssertEqual(sim.refresh(at: time).count, sounds, "sounds \(message)", line: line)
        XCTAssertEqual(sim.screen.count, onScreen, "on screen \(message)", line: line)
    }

    // MARK: Several accounts on one computer

    /// One computer's accounts, which it tells apart by `accountIdentity`: (name, percent, fetched).
    private func report(_ sim: inout AlertSimulation, _ accounts: [(String?, Double, Double)], identified: Bool = true) {
        sim.clients[0].snapshot = UsageSnapshot(generatedAt: referenceNow, host: nil, companionVersion: nil, providers: accounts.map { name, percent, fetched in
            var usage = provider(id: "openrouter", account: name, windows: [
                window(id: "weekly", kind: "weekly", label: "Weekly", percent: percent,
                       resetsAt: referenceNow.addingTimeInterval(AlertSimulation.weekEnd), windowSeconds: 604_800)])
            usage.fetchedAt = referenceNow.addingTimeInterval(fetched)
            usage.accountIdentity = identified ? "key-\(name ?? "first")" : nil
            return usage
        })
    }

    func testTheFirstOfSeveralAccountsIsNotAnUnknownOne() {
        for first in [nil, "default"] as [String?] {
            for swapped in [false, true] {
                var sim = AlertSimulation(a)
                for time in stride(from: 0.0, to: 500, by: 100) {
                    let accounts = [(first, 90.0, time), ("work" as String?, 10.0, time + 5)]
                    report(&sim, swapped ? accounts.reversed() : accounts)
                    check(&sim, at: time + 10, sounds: time == 0 ? 1 : 0, onScreen: 1, "\(first ?? "nil") \(swapped) \(time)")
                }
                report(&sim, [(first, 10, 600), ("work", 10, 600)])
                check(&sim, at: 600, sounds: 0, onScreen: 0)
            }
            var both = AlertSimulation(a)
            report(&both, [(first, 90, 0), ("work", 90, 0)])
            check(&both, at: 0, sounds: 2, onScreen: 2, "two known accounts")
        }
    }

    func testHiddenAccountsAndTheirOwnAlerts() {
        var sim = AlertSimulation(a, b)
        sim.report(a, 90, account: x, fetched: 0)
        sim.report(b, 90, account: y, fetched: 0)
        check(&sim, at: 0, sounds: 2, onScreen: 2)
        sim.settings.accounts["claude|\(y)"] = AccountSettings(shown: false)
        check(&sim, at: 100, sounds: 0, onScreen: 1)
        let (first, second) = (ProviderUsage.alertID(providerID: "claude", identityKey: "claude|\(x)"),
                               ProviderUsage.alertID(providerID: "claude", identityKey: "claude|\(y)"))
        XCTAssertTrue(AlertRules.wantsReminder(alertID: first, windowID: "five_hour", snapshot: sim.merged, settings: sim.settings))
        XCTAssertFalse(AlertRules.wantsReminder(alertID: second, windowID: "five_hour", snapshot: sim.merged, settings: sim.settings))
        // Hidden, but a provider's only account is shown all the same.
        var only = AlertSimulation(b)
        only.settings = sim.settings
        only.report(b, 90, account: y, fetched: 0)
        check(&only, at: 0, sounds: 1, onScreen: 1)
        check(&only, at: 100, sounds: 0, onScreen: 1, "its warning stays")
        XCTAssertTrue(AlertRules.wantsReminder(alertID: second, windowID: "five_hour", snapshot: only.merged, settings: only.settings))
    }

    func testAMissingAccountKeepsItsOwnReminder() {
        var sim = AlertSimulation(a)
        let id = ProviderUsage.alertID(providerID: "claude", identityKey: "claude|\(x)")
        var alerts = ProviderSettings()
        alerts.resetAlertWindows = []
        sim.settings.accounts["claude|\(x)"] = AccountSettings(alerts: alerts)
        sim.report(a, nil, fetched: 0, status: "error")
        func wants() -> Bool { AlertRules.wantsReminder(alertID: id, windowID: "five_hour", snapshot: sim.merged, settings: sim.settings) }
        XCTAssertFalse(wants())
        alerts.resetAlertWindows = ["five_hour"]
        sim.settings.accounts["claude|\(x)"] = AccountSettings(alerts: alerts)
        sim.settings.providers["claude"] = ProviderSettings()
        sim.settings.providers["claude"]?.resetAlertWindows = []
        XCTAssertTrue(wants(), "on for this account only")
    }

    // MARK: Who may end a warning

    func testComputersWithoutAccountsDoNotSpeakForEachOther() {
        var sim = AlertSimulation(a, b)
        sim.report(a, 90, id: "openrouter", fetched: 0)
        sim.report(b, 10, id: "openrouter", fetched: 0)
        check(&sim, at: 0, sounds: 1, onScreen: 1)
        for round in 1...3 {
            let time = Double(round) * 1000
            sim.offline = [a]
            sim.report(b, 10, id: "openrouter", fetched: time)
            check(&sim, at: time, sounds: 0, onScreen: 1, "asleep")
            sim.offline = []
            sim.report(a, 90, id: "openrouter", fetched: time + 500)
            check(&sim, at: time + 500, sounds: 0, onScreen: 1, "back")
        }
        sim.report(a, 10, id: "openrouter", fetched: 5000)
        check(&sim, at: 5000, sounds: 0, onScreen: 0)
        sim.report(a, 90, id: "openrouter", fetched: 6000)
        check(&sim, at: 6000, sounds: 1, onScreen: 1)
    }

    func testAFailedReadingWithoutAnAccountKeepsTheWarningUntilItsCycleEnds() {
        for status in ["error", "not_signed_in"] {
            var sim = AlertSimulation(a)
            sim.report(a, 90, account: x, fetched: 0)
            check(&sim, at: 0, sounds: 1, onScreen: 1)
            sim.report(a, nil, fetched: 100, status: status)
            check(&sim, at: 100, sounds: 0, onScreen: 1, status)
            sim.report(a, 90, account: x, fetched: 200)
            check(&sim, at: 200, sounds: 0, onScreen: 1, status)
            sim.report(a, nil, fetched: 300, status: status)
            check(&sim, at: end + 300, sounds: 0, onScreen: 0, status)
        }
    }

    func testOnlyACurrentReadingCountsAsARefill() {
        var sim = AlertSimulation(a)
        sim.report(a, 90, account: x, fetched: 0)
        check(&sim, at: 0, sounds: 1, onScreen: 1)
        sim.report(a, 0, account: x, fetched: 100, stale: true)
        check(&sim, at: 100, sounds: 0, onScreen: 1)
        sim.report(a, 0, account: x, fetched: 200, status: "error")
        check(&sim, at: 200, sounds: 0, onScreen: 1)
        sim.report(a, 90, account: x, fetched: 300)
        check(&sim, at: 300, sounds: 0, onScreen: 1)
    }

    func testAnOlderReadingIsNotARefill() {
        var sim = AlertSimulation(a, b)
        sim.report(a, 85, account: x, fetched: 0)
        sim.report(b, 60, account: x, fetched: -3600)
        check(&sim, at: 0, sounds: 1, onScreen: 1)
        sim.report(a, 86, account: x, fetched: 600)
        check(&sim, at: 600, sounds: 0, onScreen: 1)
        sim.offline = [a]
        check(&sim, at: 700, sounds: 0, onScreen: 1)
        // Newer than the alert, but older than the reading that confirmed it.
        sim.report(b, 60, account: x, fetched: 300)
        check(&sim, at: 800, sounds: 0, onScreen: 1)
        sim.report(b, 60, account: x, fetched: 900)
        check(&sim, at: 900, sounds: 0, onScreen: 0)
    }

    func testADaysOldReadingAfterALongSleepIsNotARefill() {
        var sim = AlertSimulation(a, b)
        sim.report(a, 85, account: x, fetched: 0)
        sim.report(b, 60, account: x, fetched: -2 * day)
        sim.offline = [b]
        check(&sim, at: 0, sounds: 1, onScreen: 1)
        sim.offline = [a]
        check(&sim, at: 100, sounds: 0, onScreen: 1, "the last reading, not marked stale")
        sim.report(b, 86, account: x, fetched: 200)
        check(&sim, at: 200, sounds: 0, onScreen: 1, "a new one")
        sim.report(b, 60, account: x, fetched: 300)
        check(&sim, at: 300, sounds: 0, onScreen: 0, "a refill")
    }

    func testAPartialReadingKeepsTheWarning() {
        for reset in [nil, end] {
            var sim = AlertSimulation(a, b)
            sim.report(a, 90, account: x, reset: reset, fetched: 0)
            sim.report(b, 10, account: y, fetched: 0)
            check(&sim, at: 0, sounds: 1, onScreen: 1)
            sim.report(a, nil, account: x, fetched: 100)
            check(&sim, at: 100, sounds: 0, onScreen: 1, "window missing")
            sim.report(a, nil, fetched: 200, status: "error")
            check(&sim, at: 200, sounds: 0, onScreen: 1, "account hidden by another one")
            sim.clients[0].snapshot = nil
            check(&sim, at: 300, sounds: 0, onScreen: 1, "no snapshot yet")
            sim.report(a, 90, account: x, reset: reset, fetched: 400)
            check(&sim, at: 400, sounds: 0, onScreen: 1, "back")
        }
    }

    func testAComputerWithoutAnAccountDoesNotEndAnotherAccountsWarning() {
        var sim = AlertSimulation(a, b)
        sim.report(a, 90, account: x, fetched: 0)
        sim.report(b, 10, fetched: 0)
        check(&sim, at: 0, sounds: 1, onScreen: 1)
        sim.offline = [a]
        // `ClientMerge` shows this reading under the only known account.
        sim.report(b, 10, fetched: 100)
        check(&sim, at: 100, sounds: 0, onScreen: 1)
    }

    func testRemovingTheComputerOrTurningAlertsOffClearsTheWarning() {
        var sim = AlertSimulation(a, b)
        sim.report(a, 90, account: x, fetched: 0)
        sim.report(b, nil, fetched: 0, status: "not_signed_in")
        check(&sim, at: 0, sounds: 1, onScreen: 1)
        var removed = sim
        removed.clients.removeFirst()
        check(&removed, at: 100, sounds: 0, onScreen: 0)
        var shared = sim
        shared.report(b, 90, account: x, fetched: 100)
        shared.clients.removeFirst()
        check(&shared, at: 100, sounds: 0, onScreen: 1, "another computer has the account")
        var disabled = sim, silent = sim, none = sim
        disabled.settings[.claude].enabled = false
        check(&disabled, at: 100, sounds: 0, onScreen: 0)
        silent.settings[.claude].limitAlerts = false
        check(&silent, at: 100, sounds: 0, onScreen: 0)
        none.clients = []
        check(&none, at: 100, sounds: 0, onScreen: 0)
        XCTAssertEqual(none.fired, [])
    }

    func testRemovingOneComputerKeepsTheOthersWarnings() {
        for account in [y, nil] {
            var sim = AlertSimulation(a, b)
            sim.report(a, 90, account: x, fetched: 0)
            sim.report(b, 90, account: account, reset: end + 4000, fetched: 0)
            sim.offline = [a]
            check(&sim, at: 0, sounds: 1, onScreen: 1)
            sim.offline = [b]
            check(&sim, at: 1, sounds: 1, onScreen: 2)
            let other = sim.screen[0]
            sim.clients.removeFirst()
            check(&sim, at: 2, sounds: 0, onScreen: 1, "the other one is offline")
            XCTAssertEqual(sim.screen, [other])
            sim.offline = []
            check(&sim, at: 3, sounds: 0, onScreen: 1, "the other one answers")
            XCTAssertEqual(sim.screen, [other])
        }
        // The computer left has never answered.
        var sim = AlertSimulation(a, b)
        sim.report(a, 90, account: x, fetched: 0)
        check(&sim, at: 0, sounds: 1, onScreen: 1)
        sim.clients.removeFirst()
        check(&sim, at: 1, sounds: 0, onScreen: 0)
    }

    func testRemovingAComputerDoesNotMakeASilentOneAlert() {
        for (first, second) in [(nil, nil), (nil, x), (x, nil)] as [(String?, String?)] {
            for isOffline in [false, true] {
                var sim = AlertSimulation(a, b)
                sim.report(a, 85, account: first, fetched: 0)
                check(&sim, at: 0, sounds: 1, onScreen: 1)
                sim.offline = [a]
                sim.report(b, 85, account: second, reset: end + 2, fetched: 100)
                check(&sim, at: 100, sounds: 0, onScreen: 1)
                sim.offline = isOffline ? [b] : []
                sim.clients.removeFirst()
                let message = "\(first ?? "-") \(second ?? "-") \(isOffline)"
                check(&sim, at: 200, sounds: 0, onScreen: 0, message)
                sim.offline = []
                sim.report(b, 86, account: second, reset: end + 2, fetched: 300)
                check(&sim, at: 300, sounds: 0, onScreen: 0, message)
                sim.report(b, 10, account: second, reset: end + 2, fetched: 400)
                check(&sim, at: 400, sounds: 0, onScreen: 0, message)
                sim.report(b, 86, account: second, reset: end + 2, fetched: 500)
                check(&sim, at: 500, sounds: 1, onScreen: 1, message)
            }
        }
        // Below the threshold, the other one wasn't silent because of the alert.
        var sim = AlertSimulation(a, b)
        sim.report(a, 85, fetched: 0)
        sim.report(b, 79, account: x, fetched: 0)
        check(&sim, at: 0, sounds: 1, onScreen: 1)
        sim.clients.removeFirst()
        check(&sim, at: 100, sounds: 0, onScreen: 0)
        sim.report(b, 85, account: x, fetched: 200)
        check(&sim, at: 200, sounds: 1, onScreen: 1)
        // Without its reset time, nothing tells that the other one is on the same login.
        sim = AlertSimulation(a, b)
        sim.report(a, 85, fetched: 0)
        sim.report(b, 85, account: x, reset: nil, fetched: 0)
        sim.offline = [b]
        check(&sim, at: 0, sounds: 1, onScreen: 1)
        sim.clients.removeFirst()
        check(&sim, at: 100, sounds: 0, onScreen: 0)
        sim.offline = []
        check(&sim, at: 200, sounds: 1, onScreen: 1)
    }

    // MARK: When it ends

    func testAWarningWithoutAResetTimeEnds() {
        for status in ["not_signed_in", "error"] {
            var sim = AlertSimulation(a)
            sim.report(a, 90, account: x, reset: nil, fetched: 0)
            check(&sim, at: 0, sounds: 1, onScreen: 1)
            sim.report(a, nil, account: x, fetched: 100, status: status)
            check(&sim, at: 30 * day, sounds: 0, onScreen: 1, status)
            check(&sim, at: 31 * day, sounds: 0, onScreen: 0, status)
        }
        for account in [x, nil] {
            var sim = AlertSimulation(a)
            sim.report(a, 90, account: account, reset: nil, fetched: 0)
            check(&sim, at: 0, sounds: 1, onScreen: 1)
            sim.report(a, nil, account: account, fetched: 100, status: "no_plan")
            check(&sim, at: 100, sounds: 0, onScreen: 0, "no plan")
        }
        // Still over after a month: the warning goes, and nothing sounds again.
        var sim = AlertSimulation(a)
        for round in 0...40 {
            sim.report(a, 90, account: x, reset: nil, fetched: Double(round) * day)
            check(&sim, at: Double(round) * day, sounds: round == 0 ? 1 : 0, onScreen: round < 31 ? 1 : 0)
        }
    }

    func testAResetTimeThatMovesLaterDoesNotAlertTwice() {
        var sim = AlertSimulation(a)
        sim.report(a, 90, account: x, reset: 1000, fetched: 0)
        check(&sim, at: 0, sounds: 1, onScreen: 1)
        sim.report(a, 90, account: x, reset: 1200, fetched: 1001)
        check(&sim, at: 1001, sounds: 0, onScreen: 1)
        check(&sim, at: 1299, sounds: 0, onScreen: 1)
        sim.report(a, 2, account: x, reset: 1200 + 7 * day, fetched: 1300)
        check(&sim, at: 1300, sounds: 0, onScreen: 0)
    }

    func testAResetTimeThatJumpsAndComesBackKeepsAWarning() {
        var sim = AlertSimulation(a)
        sim.report(a, 90, account: x, fetched: 0)
        check(&sim, at: 0, sounds: 1, onScreen: 1)
        sim.report(a, 90, account: x, reset: end + 400, fetched: 100)
        check(&sim, at: 100, sounds: 1, onScreen: 1, "another cycle")
        sim.report(a, 90, account: x, fetched: 200)
        check(&sim, at: 200, sounds: 0, onScreen: 1, "back")
        sim.report(a, 77, account: x, reset: end + 900, fetched: 300)
        check(&sim, at: 300, sounds: 0, onScreen: 1, "nothing to replace it")
    }

    func testSmallDriftsOfTheResetTimeDoNotAlert() {
        var sim = AlertSimulation(a)
        sim.report(a, 90, account: x, fetched: 0)
        check(&sim, at: 0, sounds: 1, onScreen: 1)
        for drift in [100.0, 200, 300, -300] {
            sim.report(a, 90, account: x, reset: end + drift, fetched: 10 + abs(drift))
            check(&sim, at: 400, sounds: 0, onScreen: 1)
        }
        sim.report(a, 90, account: x, reset: end + 301, fetched: 500)
        check(&sim, at: 500, sounds: 1, onScreen: 1)
    }

    // MARK: Refills

    func testARefillAlertsAgainButASmallDipDoesNot() {
        for reset in [end, nil] {
            var sim = AlertSimulation(a)
            for (step, (percent, sounds, onScreen)) in [(80.0, 1, 1), (75.1, 0, 1), (81, 0, 1), (75, 0, 0), (81, 1, 1)].enumerated() {
                sim.report(a, percent, account: x, reset: reset, fetched: Double(step))
                check(&sim, at: Double(step), sounds: sounds, onScreen: onScreen, "\(percent)%")
            }
        }
    }

    func testMovingTheThresholdUpAndBackKeepsTheWarning() {
        var sim = AlertSimulation(a)
        sim.report(a, 85, account: x, fetched: 0)
        check(&sim, at: 0, sounds: 1, onScreen: 1)
        for (step, threshold) in [95.0, 80, 95, 80].enumerated() {
            sim.settings[.claude].limitThreshold = threshold
            sim.report(a, 85, account: x, fetched: Double(step + 1))
            check(&sim, at: Double(step + 1), sounds: 0, onScreen: 1, "\(threshold)")
        }
    }

    func testLoweringTheThresholdNeverAlertsOnFallingUsage() {
        var sim = AlertSimulation(a)
        sim.settings[.claude].limitThreshold = 95
        sim.report(a, 96, account: x, fetched: 0)
        check(&sim, at: 0, sounds: 1, onScreen: 1)
        sim.settings[.claude].limitThreshold = 80
        sim.report(a, 88, account: x, fetched: 1)
        check(&sim, at: 1, sounds: 0, onScreen: 1)
    }

    func testAHigherThresholdReplacesTheWarning() {
        var sim = AlertSimulation(a)
        sim.report(a, 85, account: x, fetched: 0)
        check(&sim, at: 0, sounds: 1, onScreen: 1)
        sim.settings[.claude].limitThreshold = 95
        sim.report(a, 96, account: x, fetched: 1)
        check(&sim, at: 1, sounds: 1, onScreen: 1)
    }

    // MARK: One limit, one alert

    func testOneReadingWithoutAResetTimeOrAccountDoesNotAlertAgain() {
        var sim = AlertSimulation(a)
        let readings: [(String?, Double?)] = [(x, end), (x, nil), (x, end), (nil, end), (nil, nil), (x, end)]
        for (step, reading) in readings.enumerated() {
            sim.report(a, 90, account: reading.0, reset: reading.1, fetched: Double(step))
            check(&sim, at: Double(step), sounds: step == 0 ? 1 : 0, onScreen: 1, "\(step)")
        }
        // The other way round: the account and the reset time arrive after the alert.
        var late = AlertSimulation(a)
        for (step, reading) in readings.reversed().dropFirst().enumerated() {
            late.report(a, 90, account: reading.0, reset: reading.1, fetched: Double(step))
            check(&late, at: Double(step), sounds: step == 0 ? 1 : 0, onScreen: 1, "late \(step)")
        }
        late.report(a, 10, account: x, fetched: 100)
        check(&late, at: 100, sounds: 0, onScreen: 0)
    }

    func testDifferentAccountsAndProvidersAlertSeparately() {
        for reset in [end, nil] {
            var sim = AlertSimulation(a, b)
            sim.report(a, 90, account: x, reset: reset, fetched: 0)
            sim.report(b, 10, account: y, reset: reset, fetched: 0)
            check(&sim, at: 0, sounds: 1, onScreen: 1)
            sim.report(b, 90, account: y, reset: reset, fetched: 1)
            check(&sim, at: 1, sounds: 1, onScreen: 2, "another account")
            sim.report(a, 10, account: x, reset: reset, fetched: 2)
            check(&sim, at: 2, sounds: 0, onScreen: 1, "only its own")
            sim.report(a, 90, id: "openai", reset: reset, fetched: 3)
            check(&sim, at: 3, sounds: 1, onScreen: 2, "another provider")
        }
        // An unknown account on another computer may be a different one.
        var sim = AlertSimulation(a, b)
        sim.report(a, 90, account: x, fetched: 0)
        check(&sim, at: 0, sounds: 1, onScreen: 1)
        sim.offline = [a]
        sim.report(b, 90, reset: end + 4000, fetched: 1)
        check(&sim, at: 1, sounds: 1, onScreen: 2)
    }

    func testTwoComputersOnOneLoginAlertOnce() {
        for (first, second) in [(nil, nil), (nil, x), (x, nil)] as [(String?, String?)] {
            var sim = AlertSimulation(a, b)
            sim.report(a, 85, account: first, fetched: 0)
            check(&sim, at: 0, sounds: 1, onScreen: 1)
            sim.offline = [a]
            sim.report(b, 85, account: second, reset: end + 2, fetched: 100)
            check(&sim, at: 100, sounds: 0, onScreen: 1, "\(first ?? "-") \(second ?? "-")")
            sim.offline = []
            sim.report(a, 10, account: first, fetched: 200)
            sim.report(b, 10, account: second, reset: end + 2, fetched: 200)
            check(&sim, at: 200, sounds: 0, onScreen: 0, "refill")
        }
    }

    func testAlertsDueTogetherSoundOncePerAccount() {
        for accounts in [[nil, x, y], [x, nil, y], [x, y, nil]] {
            var sim = AlertSimulation(a, b, c)
            for (computer, account) in zip([a, b, c], accounts) { sim.report(computer, 90, account: account, fetched: 0) }
            check(&sim, at: 0, sounds: 2, onScreen: 2)
            XCTAssertFalse(sim.screen.contains { $0.alertID == ProviderUsage.unknownAlertID(providerID: "claude") })
            check(&sim, at: 100, sounds: 0, onScreen: 2)
        }
    }

    func testWithoutBothResetTimesAnotherComputerAlertsSeparately() {
        for (first, second) in [(end, nil), (nil, end)] as [(Double?, Double?)] {
            var sim = AlertSimulation(a, b)
            sim.report(a, 90, account: x, reset: first, fetched: 0)
            check(&sim, at: 0, sounds: 1, onScreen: 1)
            sim.offline = [a]
            sim.report(b, 90, reset: second, fetched: 100)
            check(&sim, at: 100, sounds: 1, onScreen: 2)
        }
    }

    func testComputersWithoutAccountsKeepTheirOwnWarnings() {
        var sim = AlertSimulation(a, b)
        sim.report(a, 90, id: "openrouter", fetched: 0)
        check(&sim, at: 0, sounds: 1, onScreen: 1)
        sim.offline = [a]
        sim.report(b, 90, id: "openrouter", reset: end + 4000, fetched: 100)
        check(&sim, at: 100, sounds: 1, onScreen: 2)
    }

    // MARK: Clocks and ends

    func testAnEntryNoReadingConfirmsEndsAfter31Days() {
        var sim = AlertSimulation(a)
        sim.report(a, 90, account: x, reset: nil, fetched: 0)
        check(&sim, at: 0, sounds: 1, onScreen: 1)
        sim.report(a, nil, account: x, fetched: 100, status: "error")
        check(&sim, at: 31 * day - 1, sounds: 0, onScreen: 1)
        XCTAssertEqual(sim.fired.count, 1)
        check(&sim, at: 31 * day, sounds: 0, onScreen: 0)
        XCTAssertEqual(sim.fired, [])
        sim.report(a, 90, account: x, reset: nil, fetched: 31 * day + 1)
        check(&sim, at: 31 * day + 1, sounds: 1, onScreen: 1)
    }

    func testAComputerWithAWrongClockAlertsOnceAndStillRefills() {
        for wrong in [3600, -2 * day, -29 * day, -31 * day, -40 * day, -400 * day] {
            var sim = AlertSimulation(a)
            for round in 0...3 {
                let time = Double(round) * 1000
                sim.report(a, 90, account: x, fetched: time + wrong)
                check(&sim, at: time, sounds: round == 0 ? 1 : 0, onScreen: 1, "\(wrong)")
            }
            // The clock is right again.
            sim.report(a, 10, account: x, fetched: 3100)
            check(&sim, at: 3100, sounds: 0, onScreen: 0, "\(wrong)")
        }
    }

    func testAReadingFetchedAtTheSameTimeIsNotNewer() {
        var sim = AlertSimulation(a, b)
        sim.report(a, 90, account: x, fetched: 0)
        check(&sim, at: 0, sounds: 1, onScreen: 1)
        sim.offline = [a]
        sim.report(b, 60, account: x, fetched: 0)
        check(&sim, at: 100, sounds: 0, onScreen: 1)
        sim.report(b, 60, account: x, fetched: 1)
        check(&sim, at: 200, sounds: 0, onScreen: 0)
    }

    func testAResetTimeThatArrivesLaterEndsTheEntry() {
        var sim = AlertSimulation(a)
        sim.report(a, 90, account: x, reset: nil, fetched: 0)
        check(&sim, at: 0, sounds: 1, onScreen: 1)
        sim.report(a, 90, account: x, reset: 1000, fetched: 100)
        check(&sim, at: 100, sounds: 0, onScreen: 1)
        sim.report(a, 90, account: x, reset: 1000 + 7 * day, fetched: 1300)
        check(&sim, at: 1300, sounds: 1, onScreen: 1, "next cycle")
    }

    func testAWarningEndsWithItsOwnCycle() {
        var sim = AlertSimulation(a)
        sim.report(a, 90, account: x, reset: 1400, fetched: 0)
        check(&sim, at: 0, sounds: 1, onScreen: 1)
        sim.report(a, 90, account: x, reset: 1000, fetched: 100)
        check(&sim, at: 100, sounds: 1, onScreen: 1)
        check(&sim, at: 1299, sounds: 0, onScreen: 1)
        check(&sim, at: 1300, sounds: 0, onScreen: 0)
    }

    // MARK: Alerts from 2.11.0

    func testAWarningFrom2_11_0KeepsWorking() {
        let known = ProviderUsage.alertID(providerID: "claude", identityKey: "claude|\(x)")
        let epoch = Int(referenceNow.timeIntervalSince1970 + end)
        let identifier = "threshold.\(known).weekly.80"
        XCTAssertEqual(LimitWarning.windowID(inOldIdentifier: identifier, alertID: known), "weekly")
        func old(_ alertID: String, _ epoch: Int, _ computers: Int) -> AlertSimulation {
            var sim = computers == 1 ? AlertSimulation(a) : AlertSimulation(a, b)
            sim.fired = ["\(alertID)|weekly|\(epoch)|80", "\(alertID)|weekly|\(epoch - (epoch == 0 ? 0 : 200))|80", "damaged"]
            sim.screen = [LimitWarning(identifier: "threshold.\(alertID).weekly.80", alertID: alertID, windowID: "weekly", date: referenceNow)]
            return sim
        }
        for epoch in [epoch, 0] {
            var sim = old(known, epoch, 1)
            sim.report(a, nil, fetched: 0, status: "error")
            check(&sim, at: 0, sounds: 0, onScreen: 1)
            sim.report(a, 90, account: x, fetched: 1)
            check(&sim, at: 1, sounds: 0, onScreen: 1)
            sim.report(a, 10, account: x, fetched: 2)
            check(&sim, at: 2, sounds: 0, onScreen: 0)
        }
        var ended = old(known, Int(referenceNow.timeIntervalSince1970) - 300, 1)
        check(&ended, at: 0, sounds: 0, onScreen: 0)
        // It dropped the key when the cycle ended but left the warning.
        ended = old(known, epoch, 1)
        ended.fired = []
        check(&ended, at: 0, sounds: 0, onScreen: 0)

        var unknown = old(ProviderUsage.unknownAlertID(providerID: "openrouter"), epoch, 2)
        unknown.offline = [a]
        unknown.report(a, 90, id: "openrouter", fetched: 0)
        unknown.report(b, 10, id: "openrouter", fetched: 1)
        check(&unknown, at: 1, sounds: 0, onScreen: 1)
        unknown.offline = []
        unknown.report(a, 90, id: "openrouter", fetched: 2)
        check(&unknown, at: 2, sounds: 0, onScreen: 1)
        unknown.report(a, 10, id: "openrouter", fetched: 3)
        check(&unknown, at: 3, sounds: 0, onScreen: 0)
    }

    func testAnExtremeResetDateNeitherCrashesNorStaysForever() {
        var sim = AlertSimulation(a)
        sim.report(a, 90, account: x, reset: 1e14, fetched: 0)
        check(&sim, at: 0, sounds: 1, onScreen: 1)
        check(&sim, at: 31 * day - 1, sounds: 0, onScreen: 1)
        sim.clients[0].snapshot = nil
        check(&sim, at: 31 * day, sounds: 0, onScreen: 0)
    }

    // MARK: Reset reminders

    func testAScheduledReminderSurvivesAFailedReading() {
        var sim = AlertSimulation(a, b)
        sim.report(a, nil, fetched: 0, status: "error")
        let id = ProviderUsage.alertID(providerID: "claude", identityKey: "claude|\(x)")
        func keeps(_ computer: UUID?) -> Bool {
            AlertRules.keepsReminder(alertID: id, computer: computer, snapshot: sim.merged, computers: Set(sim.clients.map(\.id)))
        }
        XCTAssertTrue(keeps(a))
        XCTAssertTrue(keeps(nil))
        XCTAssertFalse(keeps(UUID()), "computer removed")
        sim.report(b, 10, account: y, fetched: 0)
        XCTAssertTrue(keeps(a), "hidden by another account")
        XCTAssertFalse(keeps(nil))
        sim.report(a, 10, account: y, fetched: 0)
        XCTAssertTrue(keeps(a), "signed in to another account")
        sim.report(a, 0, account: x, fetched: 1)
        XCTAssertFalse(keeps(a), "read again without a reset to announce")
        sim.clients.removeLast()
        sim.report(a, 90, fetched: 2)
        XCTAssertFalse(keeps(a), "scheduled again without the account")
        sim.report(a, 90, account: x, fetched: 3)
        XCTAssertFalse(AlertRules.keepsReminder(alertID: ProviderUsage.unknownAlertID(providerID: "claude"), computer: a,
                                                snapshot: sim.merged, computers: [a]), "scheduled again with the account")
        sim.report(a, nil, fetched: 4, status: "error")
        XCTAssertTrue(keeps(a))
    }

    func testOnlyEarlierRemindersOfTheSameAccountAreSuperseded() {
        func reminder(_ id: String, _ offset: Double, account: String = "claude|a") -> AlertRules.ResetReminder {
            .init(identifier: id, identityKey: account, date: referenceNow.addingTimeInterval(offset))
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

    // MARK: Random sequences

    func testRandomSequencesOfReadings() {
        for seed in 0..<600 {
            if let failure = AlertFuzz.run(seed: UInt64(seed)) { return XCTFail("seed \(seed): \(failure)") }
        }
    }
}

/// Two computers with their own usage, or on one shared login, reporting for 60 refreshes. Readings
/// go missing, lose their account or reset time, drift, or come from the companion's cache.
enum AlertFuzz {
    private static let length: Double = 5 * 3600

    private struct Reading {
        var computer: UUID, account: String?, percent: Double, reset: Double?, fetched: Double, cycle: Int
    }

    static func run(seed: UInt64) -> String? {
        var random = SeededGenerator(state: seed)
        func chance(_ percent: Int) -> Bool { Int(random.next() % 100) < percent }
        func number(_ range: ClosedRange<Int>) -> Double { Double(range.lowerBound + Int(random.next() % UInt64(range.count))) }

        let computers = [AlertSimulation.a, AlertSimulation.b]
        // Two logins without or with accounts, then one login that both, one or no computer names.
        let world = Int(seed % 5), x = "x@example.com", isShared = world >= 2
        let accounts: [String?] = [[nil, nil], [x, "y@example.com"], [x, x], [nil, x], [nil, nil]][world]
        var sim = AlertSimulation(computers[0], computers[1])
        var usage = [number(0...90), number(0...90)], cycle = 0, time = 0.0
        var last: [Reading?] = [nil, nil]
        var readings: [Reading] = []
        /// Alerts since the last clear drop, by cycle and by computer, known account or shared login.
        var sounded = Set<String>()

        for step in 0..<60 {
            time += number(60...2400)
            if Int(time / length) != cycle { cycle = Int(time / length); usage = [0, 0] }
            for index in 0..<(isShared ? 1 : 2) {
                usage[index] = chance(8) ? number(0...100) : min(usage[index] + number(0...15), 100)
            }
            if isShared { usage[1] = usage[0] }

            sim.offline = []
            for index in 0..<2 {
                let computer = computers[index]
                if chance(20) { sim.offline.insert(computer); continue }
                if chance(10) {
                    sim.report(computer, nil, account: chance(50) ? accounts[index] : nil, fetched: time, status: "error")
                    continue
                }
                var reading = Reading(computer: computer, account: accounts[index], percent: usage[index],
                                      reset: Double(cycle + 1) * length + number(-140...140), fetched: time, cycle: cycle)
                // Without both, nothing tells that a shared login is the same one, so it may alert twice.
                let losesReset = !isShared || (world == 2 && seed % 2 == 0), losesAccount = !isShared || (world == 2 && seed % 2 == 1)
                if losesReset, chance(10) { reading.reset = nil } else if losesAccount, chance(10) { reading.account = nil }
                // A cached reading without a reset time can't be told from a new one once its cycle is over.
                if let cached = last[index], chance(15), cached.reset != nil || cached.cycle == cycle { reading = cached }
                last[index] = reading
                sim.report(computer, reading.percent, account: reading.account, reset: reading.reset, fetched: reading.fetched)
                readings.append(reading)
                if reading.percent <= 75 {
                    if isShared { sounded = [] }
                    sounded = sounded.filter { key in
                        !key.hasSuffix(computer.uuidString) && !(reading.account.map(key.hasSuffix) ?? false)
                    }
                }
            }

            let before = sim.screen
            let due = sim.refresh(at: time)
            let now = referenceNow.addingTimeInterval(time).timeIntervalSince1970
            for alert in due {
                guard let source = readings.last(where: { $0.computer == alert.provider.sourceClientID }) else { return "step \(step): no source" }
                var keys = ["\(source.cycle) \(source.computer.uuidString)"]
                if isShared { keys.append("\(source.cycle) shared") }
                if let account = source.account { keys.append("\(source.cycle) \(account)") }
                if keys.contains(where: sounded.contains) { return "step \(step): alerted twice" }
                sounded.formUnion(keys)
            }
            for warning in sim.screen {
                let limit = warning.cycle.map { $0 + 300 } ?? warning.date.timeIntervalSince1970 + 31 * 86_400
                if limit <= now { return "step \(step): outlived its cycle" }
            }
            for warning in before where !sim.screen.contains(where: { $0.identifier == warning.identifier }) {
                let isKnown = warning.alertID != ProviderUsage.unknownAlertID(providerID: "claude")
                let own = readings.filter { reading in
                    isKnown ? reading.account.map { ProviderUsage.alertID(providerID: "claude", identityKey: "claude|\($0)") } == warning.alertID
                        : reading.computer == warning.computer
                }.max { $0.fetched < $1.fetched }
                guard let own, own.cycle == cycle, own.percent >= 80 else { continue }
                if warning.date < referenceNow.addingTimeInterval(Double(cycle) * length) { continue }
                return "step \(step): cleared at \(own.percent)%"
            }
        }
        return nil
    }
}
