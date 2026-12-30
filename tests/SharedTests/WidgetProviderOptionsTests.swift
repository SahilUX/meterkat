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
        XCTAssertEqual(entry.disabledProviderLabel, "Cursor: off")
        XCTAssertFalse(WidgetProviderOptions.choices(for: [.openai]).contains(.cursor))
        XCTAssertFalse(WatchProviderOptions.choices(for: ["openai"]).contains(watch.provider))
    }
}
