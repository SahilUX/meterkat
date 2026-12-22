import XCTest

/// Codex (`openai`) windows come by their real length: `five_hour`, `weekly`, and for
/// other lengths `daily`, `monthly` or `window_<seconds>`. Titles, tiny labels and
/// settings follow the window's own id, kind and label.
final class WindowLabelsTests: XCTestCase {
    private let fiveHour = window(percent: 10, resetsAt: nil)
    private let weekly = window(id: "weekly", kind: "weekly", label: "Weekly", percent: 20, resetsAt: nil,
                                windowSeconds: 604_800)
    private let daily = window(id: "daily", kind: "daily", label: "Daily", percent: 30, resetsAt: nil,
                               windowSeconds: 86_400)
    private let monthly = window(id: "monthly", kind: "monthly", label: "Monthly", percent: 40, resetsAt: nil,
                                 windowSeconds: 2_592_000)
    private let threeDay = window(id: "window_259200", kind: "session", label: "3-day", percent: 50,
                                  resetsAt: nil, windowSeconds: 259_200)

    private func snapshot(_ providers: [ProviderUsage]) -> UsageSnapshot {
        UsageSnapshot(generatedAt: referenceNow, host: nil, companionVersion: nil, providers: providers)
    }

    // MARK: Titles

    func testTodaysCodexTitlesAreUnchanged() {
        XCTAssertEqual(fiveHour.displayTitle(providerID: "openai"), "Current session")
        XCTAssertEqual(weekly.displayTitle(providerID: "openai"), "Weekly limit")
    }

    func testCodexDailyAndMonthlyUseTheirOwnWords() {
        XCTAssertEqual(daily.displayTitle(providerID: "openai"), "Daily limit")
        XCTAssertEqual(monthly.displayTitle(providerID: "openai"), "Monthly limit")
    }

    func testCodexWindowNamedByLengthUsesItsLabel() {
        XCTAssertEqual(threeDay.displayTitle(providerID: "openai"), "3-day limit")
    }

    func testDailyKeepsFreeRequestsWordingForOtherProviders() {
        XCTAssertEqual(daily.displayTitle(providerID: "openrouter"), "Free requests today")
        XCTAssertEqual(daily.displayTitle(providerID: "gemini"), "Free requests today")
        XCTAssertEqual(daily.displayTitle(), "Free requests today")
    }

    func testPerModelTitlesNameTheirPeriod() {
        let fable = window(id: "weekly_fable", kind: "model", label: "Fable", percent: 1, resetsAt: nil)
        let gemini = window(id: "daily_gemini-2-5-pro", kind: "model", label: "2.5 Pro", percent: 1, resetsAt: nil)
        let cursor = window(id: "monthly_premium", kind: "model", label: "Premium", percent: 1, resetsAt: nil)
        let session = window(id: "five_hour_spark", kind: "model", label: "Spark", percent: 1, resetsAt: nil)
        let byLength = window(id: "window_259200_spark", kind: "model", label: "Spark 3-day", percent: 1,
                              resetsAt: nil, windowSeconds: 259_200)
        XCTAssertEqual(fable.displayTitle(providerID: "claude"), "Fable weekly")
        XCTAssertEqual(gemini.displayTitle(providerID: "gemini"), "2.5 Pro daily")
        XCTAssertEqual(cursor.displayTitle(providerID: "cursor"), "Premium monthly")
        XCTAssertEqual(session.displayTitle(providerID: "openai"), "Spark session")
        XCTAssertEqual(byLength.displayTitle(providerID: "openai"), "Spark 3-day")
    }

    func testOtherTitlesAreUnchanged() {
        let key = window(id: "key_limit", kind: "credit", label: "Key credit limit", percent: 1, resetsAt: nil)
        let odd = window(id: "something", kind: "weekly", label: "Odd one", percent: 1, resetsAt: nil)
        XCTAssertEqual(key.displayTitle(providerID: "openrouter"), "Key credit limit")
        XCTAssertEqual(odd.displayTitle(providerID: "claude"), "Odd one")
    }

    func testPeriodWord() {
        XCTAssertEqual(window(id: "weekly_fable", kind: "model", label: "F", percent: 0, resetsAt: nil).periodWord, "weekly")
        XCTAssertEqual(window(id: "daily_x", kind: "model", label: "F", percent: 0, resetsAt: nil).periodWord, "daily")
        XCTAssertEqual(window(id: "monthly_x", kind: "model", label: "F", percent: 0, resetsAt: nil).periodWord, "monthly")
        XCTAssertNil(window(id: "window_259200_x", kind: "model", label: "F", percent: 0, resetsAt: nil).periodWord)
    }

    // MARK: Widget labels

    func testTinyLabelKeepsTheLengthOfAnUnnamedWindow() {
        XCTAssertEqual(WidgetText.tinyLabel(threeDay), "3d")
        XCTAssertEqual(WidgetText.shortLabel(threeDay), "3-day")
        let hours = window(id: "window_43200", kind: "session", label: "12-hour", percent: 1, resetsAt: nil)
        let minutes = window(id: "window_1800", kind: "session", label: "30-minute", percent: 1, resetsAt: nil)
        let fractional = window(id: "window_129600", kind: "session", label: "1.5-day", percent: 1, resetsAt: nil)
        XCTAssertEqual(WidgetText.tinyLabel(hours), "12h")
        XCTAssertEqual(WidgetText.tinyLabel(minutes), "30m")
        XCTAssertEqual(WidgetText.tinyLabel(fractional), "1.5d")
        let model = window(id: "window_259200_spark", kind: "model", label: "Spark 3-day", percent: 1, resetsAt: nil)
        XCTAssertEqual(WidgetText.tinyLabel(model), "3d")
    }

    func testTinyLabelsOfNamedWindowsAreUnchanged() {
        XCTAssertEqual(WidgetText.tinyLabel(fiveHour), "5h")
        XCTAssertEqual(WidgetText.tinyLabel(weekly), "Wk")
        XCTAssertEqual(WidgetText.tinyLabel(daily), "Day")
        XCTAssertEqual(WidgetText.tinyLabel(monthly), "Mo")
        let gemini = window(id: "daily_gemini-2-5-pro", kind: "model", label: "Gemini 2.5 Pro", percent: 1, resetsAt: nil)
        let chat = window(id: "monthly_chat", kind: "model", label: "Monthly chat", percent: 1, resetsAt: nil)
        XCTAssertEqual(WidgetText.tinyLabel(gemini), "Pro")
        XCTAssertEqual(WidgetText.tinyLabel(chat), "Chat")
        XCTAssertNil(WidgetText.lengthAbbreviation("Weekly"))
        XCTAssertNil(WidgetText.lengthAbbreviation("Flash-Lite"))
        XCTAssertNil(WidgetText.lengthAbbreviation("3-days"))
    }

    func testWidgetLongLabel() {
        XCTAssertEqual(WidgetText.longLabel(slot: .fiveHour, window: fiveHour), "5-hour limit")
        XCTAssertEqual(WidgetText.longLabel(slot: .fiveHour, window: nil), "5-hour limit")
        XCTAssertEqual(WidgetText.longLabel(slot: .fiveHour, window: threeDay), "3-day limit")
        XCTAssertEqual(WidgetText.longLabel(slot: .daily, window: fiveHour), "5-hour limit")
    }

    // MARK: Reset-alert options

    func testOpenAIFallsBackToFiveHourAndWeeklyWithoutLiveWindows() {
        let expected = ["five_hour", "weekly"]
        XCTAssertEqual(ProviderID.openai.resetAlertOptions(in: nil).map(\.windowID), expected)
        XCTAssertEqual(ProviderID.openai.resetAlertOptions(in: snapshot([])).map(\.windowID), expected)
        let signedOut = provider(id: "openai", status: "not_signed_in", windows: [])
        XCTAssertEqual(ProviderID.openai.resetAlertOptions(in: snapshot([signedOut])).map(\.windowID), expected)
        let modelsOnly = provider(id: "openai", windows: [
            window(id: "weekly_spark", kind: "model", label: "Spark", percent: 1, resetsAt: nil, windowSeconds: 604_800)])
        XCTAssertEqual(ProviderID.openai.resetAlertOptions(in: snapshot([modelsOnly])).map(\.windowID), expected)
    }

    func testOpenAIOptionsForTodaysResponseAreUnchanged() {
        let today = provider(id: "openai", windows: [fiveHour, weekly])
        let options = ProviderID.openai.resetAlertOptions(in: snapshot([today]))
        XCTAssertEqual(options.map(\.windowID), ["five_hour", "weekly"])
        XCTAssertEqual(options.map(\.title), ["5-hour reset", "Weekly reset"])
        XCTAssertEqual(options.map(\.chip), ["5h", "Weekly"])
    }

    func testOpenAIOptionsFollowLiveWindowsShortestFirst() {
        let live = provider(id: "openai", windows: [weekly, threeDay, daily, window(
            id: "weekly_spark", kind: "model", label: "Spark", percent: 1, resetsAt: nil, windowSeconds: 604_800)])
        let options = ProviderID.openai.resetAlertOptions(in: snapshot([live]))
        XCTAssertEqual(options.map(\.windowID), ["daily", "window_259200", "weekly"])
        XCTAssertEqual(options.map(\.title), ["Daily reset", "3-day reset", "Weekly reset"])
        XCTAssertEqual(options.map(\.chip), ["Daily", "3-day", "Weekly"])
    }

    func testOpenAIOptionsMergeTwoAccountsWithoutDuplicates() {
        let first = provider(id: "openai", account: "a@example.com", windows: [fiveHour, weekly])
        let second = provider(id: "openai", account: "b@example.com", windows: [threeDay, weekly])
        let options = ProviderID.openai.resetAlertOptions(in: snapshot([first, second]))
        XCTAssertEqual(options.map(\.windowID), ["five_hour", "window_259200", "weekly"])
    }

    func testOtherProvidersKeepTheirKnownSlots() {
        let live = provider(id: "claude", windows: [threeDay])
        for id in ProviderID.allCases where id != .openai {
            XCTAssertEqual(id.resetAlertOptions(in: snapshot([live])).map(\.windowID),
                           id.knownSlots.map(\.windowID), "\(id)")
        }
        XCTAssertEqual(ProviderID.claude.resetAlertOptions(in: nil).map(\.windowID),
                       ["five_hour", "weekly", "weekly_fable"])
    }

    func testSavedResetChoicesKeepWorking() throws {
        // Stored values are window ids, which a new window length doesn't rename.
        var settings = try decodeUsage(ProviderSettings.self, #"{"resetAlertWindows":["five_hour","weekly"]}"#)
        XCTAssertTrue(settings.announcesReset(of: "five_hour"))
        XCTAssertTrue(settings.announcesReset(of: "weekly"))
        XCTAssertFalse(settings.announcesReset(of: "window_259200"))
        settings.resetAlertWindows.insert("window_259200")
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(ProviderSettings.self, from: data)
        XCTAssertTrue(decoded.announcesReset(of: "window_259200"))
        XCTAssertEqual(ProviderSettings().resetAlertWindows, ["five_hour"])
    }

    // MARK: Widget slots and the window a widget shows

    func testOpenAIWidgetAcceptsEveryNamedLength() {
        XCTAssertEqual(ProviderID.openai.widgetSlots, [.fiveHour, .weekly, .daily, .monthly])
        for id in ProviderID.allCases where id != .openai {
            XCTAssertEqual(id.widgetSlots, id.knownSlots, "\(id)")
        }
    }

    func testWidgetShowsTheChosenWindowWhenReported() {
        let today = provider(id: "openai", windows: [fiveHour, weekly])
        XCTAssertEqual(today.widgetWindow(for: .fiveHour)?.id, "five_hour")
        XCTAssertEqual(today.widgetWindow(for: .weekly)?.id, "weekly")
    }

    func testOpenAIWidgetFallsBackToTheNearestLiveWindow() {
        let changed = provider(id: "openai", windows: [threeDay, weekly])
        XCTAssertEqual(changed.widgetWindow(for: .fiveHour)?.id, "window_259200")
        XCTAssertEqual(changed.widgetWindow(for: .daily)?.id, "window_259200")
        XCTAssertEqual(changed.widgetWindow(for: .weekly)?.id, "weekly")
        XCTAssertEqual(changed.widgetWindow(for: .monthly)?.id, "weekly")
        XCTAssertNil(changed.widgetWindow(for: .fable))
        // Today's response: a Daily widget lands on 5-hour, as the old forced choice did.
        let today = provider(id: "openai", windows: [fiveHour, weekly])
        XCTAssertEqual(today.widgetWindow(for: .daily)?.id, "five_hour")
        XCTAssertNil(provider(id: "openai", windows: []).widgetWindow(for: .fiveHour))
    }

    func testOtherProvidersDoNotFallBack() {
        let claude = provider(id: "claude", windows: [fiveHour])
        XCTAssertNil(claude.widgetWindow(for: .weekly))
        XCTAssertNil(claude.widgetWindow(for: .fable))
        let gemini = provider(id: "gemini", windows: [daily])
        XCTAssertNil(gemini.widgetWindow(for: .monthly))
        XCTAssertNil(provider(id: "zai", windows: [monthly]).widgetWindow(for: .fiveHour))
        XCTAssertNil(provider(id: "kimi", windows: [weekly]).widgetWindow(for: .fiveHour))
        XCTAssertEqual(provider(id: "zai", windows: [weekly]).widgetWindow(for: .weekly)?.id, "weekly")
        XCTAssertTrue(ProviderID.zai.widgetSlots.contains(.weekly))
        XCTAssertTrue(ProviderID.kimi.widgetSlots.contains(.monthly))
        // A Cursor plan has one of the two, and the widget may be set to the other.
        XCTAssertEqual(provider(id: "cursor", windows: [weekly]).widgetWindow(for: .monthly)?.id, "weekly")
        XCTAssertEqual(provider(id: "cursor", windows: [monthly]).widgetWindow(for: .weekly)?.id, "monthly")
        XCTAssertNil(provider(id: "cursor", windows: [monthly]).widgetWindow(for: .fiveHour))
    }

    /// Claude Ultra has no 5-hour window: a Claude 5-hour widget shows the weekly.
    func testClaudeFiveHourWidgetFallsBackToWeeklyWithoutASession() {
        let fable = window(id: "weekly_fable", kind: "model", label: "Fable", percent: 90, resetsAt: nil,
                           windowSeconds: 604_800)
        let ultra = provider(id: "claude", windows: [fable, weekly])
        XCTAssertEqual(ultra.widgetWindow(for: .fiveHour)?.id, "weekly")
        XCTAssertEqual(WidgetText.longLabel(slot: .fiveHour, window: ultra.widgetWindow(for: .fiveHour)),
                       "Weekly limit")
        XCTAssertNil(provider(id: "claude", windows: [fable]).widgetWindow(for: .fiveHour))
        XCTAssertNil(provider(id: "claude", windows: []).widgetWindow(for: .fiveHour))
        XCTAssertNil(ultra.widgetWindow(for: .monthly))
        // Codex keeps its nearest-length fallback.
        XCTAssertEqual(provider(id: "openai", windows: [weekly]).widgetWindow(for: .fiveHour)?.id, "weekly")
    }
}
