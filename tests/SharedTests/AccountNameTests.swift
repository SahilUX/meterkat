import XCTest

/// The naming cases are the same as in `AccountNameTest` of the Android app.
final class AccountNameTests: XCTestCase {
    private func short(_ names: [String?], _ limit: Int) -> [String] {
        names.indices.map { AccountName.short(names, at: $0, limit: limit) }
    }

    func testShortNames() {
        XCTAssertEqual(short(["sam@example.com", "second.account@example.com"], 14), ["sam", "second.account"])
        XCTAssertEqual(short(["sam@example.com", "second.account@example.com"], 11), ["sam", "second"])
        // One name at two domains.
        XCTAssertEqual(short(["sam@example.com", "sam@studio.org"], 14), ["example.com", "studio.org"])
        XCTAssertEqual(short(["default", "work", nil], 11), ["Default", "work", "Account 3"])
        XCTAssertEqual(short(["~/.codex", "~/.codex_2"], 11), ["codex", "codex_2"])
        XCTAssertEqual(short(["C:\\Users\\sam\\.gemini-work", "octocat"], 11), ["gemini-work", "octocat"])
        XCTAssertEqual(short(["work", "work (Mini)"], 11), ["work", "Mini"])
        // Cut at the end, never in the middle, and never into another account's name.
        XCTAssertEqual(short(["averyveryverylongname@example.com", "b@example.com"], 11), ["averyveryv…", "b"])
        XCTAssertEqual(short(["alexanderthegreat@a.com", "alexanderthegrand@a.com"], 11), ["Account 1", "Account 2"])
        XCTAssertEqual(short(["team.design@a.com", "team.develop@a.com"], 8), ["Account 1", "Account 2"])
    }

    func testFullNames() {
        let names: [String?] = ["default", nil, "sam@example.com", " "]
        XCTAssertEqual(names.indices.map { AccountName.full(names, at: $0) }, ["Default", "Account 2", "sam@example.com", "Account 4"])
    }

    // MARK: Settings

    private func account(_ id: String, _ name: String, _ percent: Double) -> ProviderUsage {
        provider(id: id, account: name, windows: [window(percent: percent, resetsAt: referenceNow.addingTimeInterval(3600))])
    }

    private lazy var snapshot = UsageSnapshot(generatedAt: referenceNow, providers: [
        account("claude", "solo@example.com", 5), account("openai", "one@example.com", 35),
        account("openai", "two@example.com", 95), account("openai", "three@example.com", 60)
    ])

    func testOnlySeveralVisibleAccountsAreNamed() {
        var settings = UsageSettings()
        XCTAssertEqual(settings.displayed(snapshot).providers.map(\.accountNumber), [nil, 1, 2, 3])
        XCTAssertNil(settings.displayed(snapshot).providers[0].shortAccount(14))
        settings.setShown(false, snapshot.providers[1])
        let shown = settings.displayed(snapshot).providers
        XCTAssertEqual(shown.map { $0.shortAccount(14) }, [nil, "two", "three"])
        XCTAssertEqual(shown.map { $0.spokenName("ChatGPT") }[1], "ChatGPT, account 1, two@example.com")
        settings.setShown(false, snapshot.providers[2])
        XCTAssertEqual(settings.displayed(snapshot).providers.map(\.account), ["solo@example.com", "three@example.com"])
        XCTAssertEqual(settings.displayed(snapshot).providers.map(\.accountNumber), [nil, nil])
    }

    func testOrderKeepsHiddenAccountsInPlace() {
        var settings = UsageSettings()
        settings.setShown(false, snapshot.providers[2])
        settings.reorderAccounts([snapshot.providers[3], snapshot.providers[2], snapshot.providers[1]])
        XCTAssertEqual(settings.accounts(of: .openai, in: snapshot).map(\.account), ["three@example.com", "two@example.com", "one@example.com"])
        XCTAssertEqual(settings.displayed(snapshot).provider(.openai)?.account, "three@example.com")
        XCTAssertEqual(settings.displayed(snapshot).providers.map(\.id), ["claude", "openai", "openai"])
    }

    func testAnAccountFollowsItsProvidersAlertsUntilItHasItsOwn() throws {
        var settings = UsageSettings()
        settings[.openai].limitThreshold = 65
        let one = snapshot.providers[1], two = snapshot.providers[2]
        XCTAssertEqual(settings.alerts(for: one).limitThreshold, 65)
        var own = settings.alerts(for: one)
        own.limitAlerts = false
        settings.setAlerts(own, for: one)
        XCTAssertFalse(settings.alerts(for: one).limitAlerts)
        XCTAssertTrue(settings.alerts(for: two).limitAlerts)
        settings = try JSONDecoder().decode(UsageSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertFalse(settings.alerts(for: one).limitAlerts)
        settings.setAlerts(nil, for: one)
        XCTAssertEqual(settings.accounts, [:])
        // Settings saved by an earlier build.
        let old = Data(#"{"providers":{"openai":{"enabled":true,"limitThreshold":70}}}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(UsageSettings.self, from: old).alerts(for: two).limitThreshold, 70)
    }

    // MARK: Widgets

    func testAWidgetsListsHaveARowPerAccount() throws {
        let settings = UsageSettings(), shown = settings.displayed(snapshot)
        let accounts = WidgetText.visibleAccounts(snapshot: shown, settings: settings)
        XCTAssertEqual(accounts.map { $0.shortName(11) }, ["Claude", "one", "two", "three"])
        XCTAssertEqual(WidgetText.leading(snapshot: shown, settings: settings, at: referenceNow)?.account.usage.account, "two@example.com")
        // An account at 90% or more is never the one left out.
        XCTAssertEqual(WidgetText.accountRows(accounts, count: 2, at: referenceNow).map { $0.shortName(11) }, ["Claude", "two"])
        XCTAssertEqual(WidgetText.cacheLine(accounts, snapshot: shown, isStale: false, now: referenceNow), nil)
    }

    func testAWidgetSetToAHiddenAccountSaysSo() throws {
        var settings = UsageSettings()
        settings.setShown(false, snapshot.providers[2])
        func text(_ name: String) throws -> String {
            let chosen = settings.displayed(snapshot).choosing(account: name, of: .openai, hidden: settings.hiddenAccounts(in: snapshot))
            let usage = try XCTUnwrap(chosen.provider(.openai))
            XCTAssertEqual(usage.accountTitle, name)
            return WidgetText.unavailable(snapshot: chosen, usage: usage)
        }
        XCTAssertEqual(try text("two@example.com"), "Turned off in Meterkat")
        XCTAssertEqual(try text("gone@example.com"), "Account not found")
    }
}
