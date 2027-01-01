import XCTest

/// Hiding, ordering and alerts per account, and what the Watch gets of them.
final class AccountSettingsTests: XCTestCase {
    private func usage(_ id: String, _ account: String?, _ percent: Double, status: String = "ok") -> ProviderUsage {
        provider(id: id, account: account, status: status, windows: [
            window(percent: percent, resetsAt: referenceNow.addingTimeInterval(3600))
        ])
    }

    private var one: ProviderUsage { usage("claude", "one@example.com", 10) }
    private var two: ProviderUsage { usage("claude", "two@example.com", 80) }
    private var three: ProviderUsage { usage("claude", "three@example.com", 40) }

    private func snapshot(_ providers: [ProviderUsage]) -> UsageSnapshot {
        UsageSnapshot(generatedAt: referenceNow, providers: providers)
    }

    func testSettingsSavedBeforeAccountsKeepTheirMeaning() throws {
        let json = #"{"providers":{"claude":{"enabled":true,"limitAlerts":true,"limitThreshold":90,"resetAlertWindows":["weekly"]}}}"#
        let settings = try JSONDecoder().decode(UsageSettings.self, from: Data(json.utf8))
        XCTAssertTrue(settings.isShown(two))
        XCTAssertEqual(settings.alerts(for: one).limitThreshold, 90)
        XCTAssertEqual(settings.alerts(for: two), settings[.claude])
        XCTAssertEqual(settings.displayed(snapshot([one, two])).providers.map(\.account), ["one@example.com", "two@example.com"])
    }

    func testOwnAlertsStayWithTheAccountAndCanBeDropped() throws {
        var settings = UsageSettings()
        settings[.claude].limitThreshold = 90
        var own = settings[.claude]
        own.limitThreshold = 60
        settings.setAlerts(own, for: two)
        settings[.claude].limitThreshold = 70
        XCTAssertEqual(settings.alerts(for: one).limitThreshold, 70)
        XCTAssertEqual(settings.alerts(for: two).limitThreshold, 60)
        XCTAssertEqual(try JSONDecoder().decode(UsageSettings.self, from: JSONEncoder().encode(settings)), settings)
        settings.setAlerts(nil, for: two)
        XCTAssertEqual(settings.alerts(for: two).limitThreshold, 70)
        XCTAssertTrue(settings.accounts.isEmpty)
    }

    func testAHiddenAccountLeavesNoNumberOrName() {
        var settings = UsageSettings()
        let all = snapshot([one, usage("openai", "other@example.com", 5), two, three])
        settings.setShown(false, one)
        let shown = settings.displayed(all).providers
        XCTAssertEqual(shown.map(\.account), ["two@example.com", "three@example.com", "other@example.com"])
        XCTAssertEqual(shown.map(\.accountNumber), [1, 2, nil])
        XCTAssertEqual(settings.hiddenAccounts(in: all).map(\.account), ["one@example.com"])
        settings.setShown(false, two)
        XCTAssertEqual(settings.displayed(all).providers.map(\.accountNumber), [nil, nil])
    }

    /// What the badges, the menu bar and VoiceOver on the Mac use.
    func testNumberedNameFollowsOrderAndHiding() {
        var settings = UsageSettings()
        let all = snapshot([one, usage("openai", "other@example.com", 5), two, three])
        func numbers() -> [Int?] { settings.displayed(all).providers.map(\.accountNumber) }
        func names() -> [String] { settings.displayed(all).providers.map(\.numberedName) }
        let claude = one.name, other = usage("openai", nil, 0).name
        settings.reorderAccounts([three, one, two])
        XCTAssertEqual(names(), ["\(claude) account 1", "\(claude) account 2", "\(claude) account 3", other])
        settings.setShown(false, one)
        XCTAssertEqual(numbers(), [1, 2, nil])
        XCTAssertEqual(names(), ["\(claude) account 1", "\(claude) account 2", other])
        settings.setShown(false, two)
        XCTAssertEqual(names(), [claude, other])
    }

    /// Gemini's first account is detected without an id, and its reading has one.
    func testTheFirstAccountIsFoundUnderAnIdOfItsOwn() {
        func entry(_ account: String, _ id: String?) -> ProviderUsage {
            var entry = usage("gemini", account, 1)
            entry.accountId = id
            return entry
        }
        let entries = [entry("one@example.com", "login-1"), entry("two@example.com", "folder-2")]
        XCTAssertEqual(entries.account(id: nil, isFirst: true, others: ["folder-2"])?.account, "one@example.com")
        XCTAssertEqual(entries.account(id: "other", isFirst: true, others: ["folder-2"])?.account, "one@example.com")
        XCTAssertEqual(entries.account(id: "folder-2", isFirst: false, others: [nil])?.account, "two@example.com")
        XCTAssertNil(entries.account(id: "gone", isFirst: false, others: [nil]))
        XCTAssertNil(entries.account(id: nil, isFirst: true, others: []), "Two candidates: no guess")
        XCTAssertNil([entries[1]].account(id: nil, isFirst: true, others: ["folder-2"]), "The first one is away")
        let old = [entry("one@example.com", nil), entries[1]]
        XCTAssertEqual(old.account(id: nil, isFirst: true, others: ["folder-2"])?.account, "one@example.com")
    }

    /// The setting can't be changed any more once the account is the only one, so it mustn't blank the provider.
    func testAHiddenAccountShowsWhenItIsTheOnlyOneLeft() {
        var settings = UsageSettings()
        settings.setShown(false, one)
        XCTAssertEqual(settings.displayed(snapshot([one])).providers.count, 1)
        XCTAssertTrue(settings.hiddenAccounts(in: snapshot([one])).isEmpty)
    }

    func testReorderKeepsAccountsThatAreAwayAndNewOnesLast() {
        var settings = UsageSettings()
        settings.reorderAccounts([three, one, two])
        XCTAssertEqual(settings.displayed(snapshot([one, two, three])).providers.map(\.account),
                       ["three@example.com", "one@example.com", "two@example.com"])
        let new = usage("claude", "new@example.com", 1)
        XCTAssertEqual(settings.displayed(snapshot([new, one, three])).providers.map(\.account),
                       ["three@example.com", "one@example.com", "new@example.com"])
    }

    // MARK: Watch

    private func payload(_ settings: UsageSettings = UsageSettings()) throws -> WatchUsage {
        let usage = WatchUsage(snapshot: snapshot([one, two, three]), settings: settings, now: referenceNow)
        return try JSONDecoder().decode(WatchUsage.self, from: JSONEncoder().encode(usage))
    }

    func testWatchFollowsTheOrderAndHidesAccounts() throws {
        var settings = UsageSettings()
        settings.reorderAccounts([three, one, two])
        settings.setShown(false, one)
        let watch = try payload(settings)
        XCTAssertEqual(watch.providers.map(\.account), ["three@example.com", "two@example.com"])
        XCTAssertEqual(watch.snapshot.providers.map(\.accountNumber), [1, 2])
        XCTAssertEqual(watch.shortAccount(of: watch.providers[1], limit: 14), "two")
    }

    func testComplicationShowsTheChosenAccountNeverAnother() throws {
        let watch = try payload()
        func limit(_ account: String?) -> WatchLimit? {
            WatchComplication.resolve(WatchLimitChoice(provider: .claude, slot: .fiveHour, account: account), in: watch.snapshot, at: referenceNow)
        }
        XCTAssertEqual(limit("one@example.com")?.window.percent, 10)
        XCTAssertEqual(limit(nil)?.provider.account, "two@example.com", "Without an account: the most used one")
        XCTAssertEqual(limit("")?.provider.account, "two@example.com")
        XCTAssertNil(limit("gone@example.com"))
        XCTAssertEqual(limit(nil)?.tinyLabel, "5h #2")
    }

    func testComplicationSaysWhyAnAccountIsMissing() throws {
        var settings = UsageSettings()
        settings.setShown(false, one)
        let watch = try payload(settings)
        func reason(_ account: String, enabled: [String]? = nil) -> WatchUnavailable? {
            WatchComplication.unavailable(WatchLimitChoice(provider: .claude, slot: nil, account: account), usage: watch, enabledProviderIDs: enabled)
        }
        XCTAssertEqual(reason("one@example.com"), WatchUnavailable(title: "Claude one", reason: "Turned off in Meterkat", value: "Off"))
        XCTAssertEqual(reason("gone@example.com"), WatchUnavailable(title: "Claude gone", reason: "Account not found", value: "N/A"))
        XCTAssertEqual(reason("gone@example.com")?.inlineVariants, ["Claude gone: Account not found", "Claude gone: no data", "N/A"])
        XCTAssertEqual(reason("one@example.com")?.inlineVariants, ["Claude one: Turned off in Meterkat", "Claude one: off", "Off"])
        XCTAssertNil(reason("two@example.com"))
        XCTAssertEqual(reason("two@example.com", enabled: [])?.text, "Claude: off")
    }

    func testComplicationTextNamesTheAccount() throws {
        let watch = try payload()
        let choice = WatchLimitChoice(provider: .claude, slot: .fiveHour, account: "two@example.com")
        let limit = try XCTUnwrap(WatchComplication.resolve(choice, in: watch.snapshot, at: referenceNow))
        XCTAssertEqual(WatchComplication.inlineVariants(limit: limit, choice: choice, isSample: false, at: referenceNow),
                       ["Claude two 80% · 1h 0m", "Claude two 80%", "Claude #2 80%"])
        XCTAssertTrue(WatchComplication.spokenSummary(limit, at: referenceNow).hasPrefix("Claude, account 2, two@example.com"))
    }

    /// An iPhone from before accounts had names of their own sends only the account.
    func testAnOlderPayloadStillFindsTheAccount() throws {
        var watch = try payload()
        watch.providers.indices.forEach { watch.providers[$0].accountNames = nil }
        let choice = WatchLimitChoice(provider: .claude, slot: nil, account: "One@example.com")
        XCTAssertEqual(WatchComplication.resolve(choice, in: watch.snapshot, at: referenceNow)?.window.percent, 10)
    }
}
