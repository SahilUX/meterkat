import XCTest

final class WidgetProviderOptionsTests: XCTestCase {
    func testEnabledProvidersFollowSettingsOrder() {
        var settings = UsageSettings()
        for id in ProviderID.allCases {
            settings[id].enabled = [.openai, .gemini].contains(id)
        }
        settings.reorder(to: [.gemini, .claude, .openai])

        let providers = settings.addedProviders(in: nil)
        XCTAssertEqual(WidgetProviderOptions.choices(for: providers), [.gemini, .openai])
        XCTAssertEqual(WatchProviderOptions.choices(for: providers.map(\.rawValue)), [.mostUsed, .gemini, .openai])
    }

    func testUnsavedProvidersWithoutUsageAreNotOffered() {
        var settings = UsageSettings()
        settings[.gemini].enabled = true
        XCTAssertEqual(WidgetProviderOptions.choices(for: settings.addedProviders(in: nil)), [.gemini])
    }

    func testPickerFallbacks() {
        XCTAssertEqual(WidgetProviderOptions.choices(for: UsageSettings().addedProviders(in: nil)), [.claude])
        XCTAssertEqual(WidgetProviderOptions.choices(for: []), [.claude])
        XCTAssertEqual(WatchProviderOptions.choices(for: nil), [.mostUsed])
        XCTAssertEqual(WatchProviderOptions.choices(for: ["future-provider"]), [.mostUsed])
        XCTAssertEqual(WatchProviderOptions.choices(for: []), [.mostUsed])
    }

    func testUnsetLegacyProviderStaysClaudeWhenPickerStartsWithAnotherProvider() {
        XCTAssertEqual(WidgetProviderOptions.choices(for: [.openai, .claude]).first, .openai)
        let single = UsageLimitIntent()
        let multiple = ProviderLimitsIntent()
        single.provider = nil
        multiple.provider = nil
        XCTAssertEqual(single.selectedProvider, .claude)
        XCTAssertEqual(multiple.selectedProvider, .claude)
    }

    func testExistingChoiceCanStillBeUsedOutsideThePicker() {
        let single = UsageLimitIntent()
        let multiple = ProviderLimitsIntent()
        let watch = WatchLimitIntent()
        single.provider = ProviderChoice(rawValue: "cursor")
        multiple.provider = ProviderChoice(rawValue: "cursor")
        watch.provider = WatchProviderChoice(rawValue: "cursor") ?? .mostUsed

        XCTAssertEqual(single.selectedProvider, .cursor)
        XCTAssertEqual(multiple.selectedProvider, .cursor)
        XCTAssertEqual(watch.choice.provider, .cursor)
        let entry = WatchLimitEntry(date: .now, usage: nil, choice: watch.choice, enabledProviderIDs: ["openai"])
        XCTAssertEqual(entry.unavailable?.text, "Cursor: off")
        XCTAssertFalse(WidgetProviderOptions.choices(for: [.openai]).contains(.cursor))
        XCTAssertFalse(WatchProviderOptions.choices(for: ["openai"]).contains(watch.provider))
    }

    private func usage(_ id: String, _ account: String?, _ percent: Double) -> ProviderUsage {
        ProviderUsage(id: id, name: id, plan: nil, account: account, status: "ok", error: nil, fetchedAt: nil,
                      windows: [UsageWindow(id: "weekly", kind: "weekly", label: "Weekly", percent: percent,
                                            resetsAt: nil, windowSeconds: nil)],
                      details: nil, breakdown: nil)
    }

    func testWidgetShowsTheChosenAccountOnly() {
        let snapshot = UsageSnapshot(generatedAt: referenceNow, providers: [
            usage("claude", "solo@example.com", 5), usage("openai", "one@example.com", 35),
            usage("openai", "Two@example.com", 47)
        ])
        XCTAssertEqual(snapshot.accountChoices(of: .openai), ["one@example.com", "Two@example.com"])
        XCTAssertEqual(snapshot.accountChoices(of: nil), ["one@example.com", "Two@example.com"])
        XCTAssertEqual(snapshot.accountChoices(of: .claude), [])
        func shown(_ account: String?, _ id: ProviderID = .openai) -> Double? {
            snapshot.choosing(account: account, of: id).provider(id)?.windows.first?.percent
        }
        XCTAssertEqual(shown(nil), 35)
        XCTAssertEqual(shown("two@example.com"), 47)
        XCTAssertNil(shown("gone@example.com"))
        // The widget was moved to Claude and still holds a ChatGPT account.
        XCTAssertNil(shown("two@example.com", .claude))
        XCTAssertEqual(snapshot.choosing(account: "two@example.com", of: .openai).providers.count, 2)
    }

    func testAChosenAccountThatIsGoneIsNamedAsUnavailable() throws {
        // Another provider has an account of the same name.
        let snapshot = UsageSnapshot(generatedAt: referenceNow, providers: [
            usage("claude", "work", 5), usage("openai", "one@example.com", 35), usage("openai", "two@example.com", 47)
        ])
        let shown = try XCTUnwrap(snapshot.choosing(account: "work", of: .openai).provider(.openai))
        XCTAssertEqual(shown.account, "work")
        XCTAssertTrue(shown.windows.isEmpty)
        XCTAssertEqual(WidgetText.unavailable(snapshot: snapshot, usage: shown), "Account not found")
        XCTAssertEqual(snapshot.choosing(account: "work", of: .claude).provider(.claude)?.windows.first?.percent, 5)
    }

    func testWatchKeepsAccountsApart() throws {
        let one = usage("openai", "one@example.com", 35), two = usage("openai", "two@example.com", 47)
        let solo = usage("claude", "solo@example.com", 5)
        let watch = WatchUsage(snapshot: UsageSnapshot(generatedAt: referenceNow, providers: [solo, one, two]))
        XCTAssertEqual(watch.providers.map(\.account), [nil, "one@example.com", "two@example.com"])
        XCTAssertEqual(Set(watch.providers.map(\.key)).count, 3)
        let decoded = try JSONDecoder().decode(WatchUsage.self, from: JSONEncoder().encode(watch))
        XCTAssertEqual(decoded.snapshot.providers.map(\.identityKey),
                       ["claude|unknown", "openai|one@example.com", "openai|two@example.com"])
    }
}
