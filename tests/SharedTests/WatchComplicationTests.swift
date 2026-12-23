import XCTest

final class WatchComplicationTests: XCTestCase {
    private let now = referenceNow

    private func in_(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(seconds) }

    private func watchWindow(_ id: String, _ label: String, _ percent: Double, resetsIn seconds: TimeInterval?) -> WatchWindow {
        WatchWindow(id: id, label: label, percent: percent, resetsAt: seconds.map { in_($0) })
    }

    /// Claude 5h 40%, weekly 62%; OpenAI 5h 12%, weekly 62%; Copilot monthly 90%; Cursor not signed in.
    private func usage(updatedAgo: TimeInterval = 60, isSample: Bool? = nil) -> WatchUsage {
        WatchUsage(
            updatedAt: in_(-updatedAgo),
            providers: [
                WatchProvider(id: "claude", name: "Claude", status: "ok", windows: [
                    watchWindow("five_hour", "5-hour", 40, resetsIn: 2 * 3600 + 14 * 60),
                    watchWindow("weekly", "Weekly", 62, resetsIn: 3 * 86_400),
                    watchWindow("weekly_fable", "Fable", 7, resetsIn: 3 * 86_400)
                ]),
                WatchProvider(id: "openai", name: "ChatGPT Codex", status: "ok", windows: [
                    watchWindow("five_hour", "5-hour", 12, resetsIn: 3600),
                    watchWindow("weekly", "Weekly", 62, resetsIn: 5 * 86_400)
                ]),
                WatchProvider(id: "copilot", name: "Copilot", status: "ok", windows: [
                    watchWindow("monthly", "Monthly", 90, resetsIn: 12 * 86_400)
                ]),
                WatchProvider(id: "cursor", name: "Cursor", status: "not_signed_in", windows: [])
            ],
            isSample: isSample)
    }

    private func resolve(_ choice: WatchLimitChoice, _ usage: WatchUsage, at date: Date? = nil) -> WatchLimit? {
        WatchComplication.resolve(choice, in: usage.snapshot, at: date ?? now)
    }

    // MARK: - Payload

    func testPayloadWithoutSampleFlagStillDecodes() throws {
        // An iPhone build from before demo mode sends no isSample.
        let json = #"{"updatedAt":0,"providers":[{"id":"claude","name":"Claude","status":"ok","windows":[{"id":"five_hour","label":"5-hour","percent":42}]}]}"#
        let payload = try JSONDecoder().decode(WatchUsage.self, from: Data(json.utf8))
        XCTAssertNil(payload.isSample)
        XCTAssertEqual(payload.providers.first?.windows.first?.percent, 42)
    }

    func testPayloadIgnoresFieldsAddedLater() throws {
        let json = #"{"updatedAt":0,"future":1,"providers":[{"id":"claude","name":"Claude","status":"ok","extra":true,"windows":[]}]}"#
        XCTAssertNoThrow(try JSONDecoder().decode(WatchUsage.self, from: Data(json.utf8)))
    }

    func testPayloadFromSnapshotMarksSampleAndFreezesPercent() throws {
        let snapshot = UsageSnapshot(generatedAt: now, host: nil, companionVersion: nil, providers: [
            provider(windows: [
                window(percent: 80, resetsAt: in_(-60)),     // already reset: back to 0%
                window(id: "weekly", kind: "weekly", label: "Weekly", percent: 30, resetsAt: in_(3600))
            ])
        ])
        let real = WatchUsage(snapshot: snapshot, now: now)
        XCTAssertNil(real.isSample)
        XCTAssertEqual(real.providers[0].windows.map(\.percent), [0, 30])
        XCTAssertEqual(WatchUsage(snapshot: snapshot, isSample: true, now: now).isSample, true)
    }

    func testSnapshotKeepsWindowsAndGivesThemKinds() throws {
        let snapshot = usage().snapshot
        XCTAssertEqual(snapshot.generatedAt, in_(-60))
        XCTAssertEqual(snapshot.providers.map(\.id), ["claude", "openai", "copilot", "cursor"])
        let claude = try XCTUnwrap(snapshot.provider(.claude))
        XCTAssertEqual(claude.windows.map(\.kind), ["session", "weekly", "model"])
        XCTAssertEqual(claude.window(.fable)?.percent, 7)
        XCTAssertEqual(WatchComplication.kind(ofWindow: "daily_gemini-2.5-pro"), "model")
        XCTAssertEqual(WatchComplication.kind(ofWindow: "key_limit"), "credit")
        XCTAssertEqual(WatchComplication.kind(ofWindow: "something_new"), "other")
    }

    func testAppGroupMatchesEveryTargetThatSharesIt() throws {
        XCTAssertEqual(WatchUsageStore.appGroup, "group.com.sahil.meterkat")
        // The Watch app writes, its widget extension reads, and the iPhone app and widgets already use the group.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for path in ["App/Meterkat.entitlements", "Widgets/MeterkatWidgets.entitlements",
                     "Watch/MeterkatWatch.entitlements", "WatchWidgets/MeterkatWatchWidgets.entitlements"] {
            let data = try Data(contentsOf: root.appendingPathComponent(path))
            let plist = try XCTUnwrap(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
            XCTAssertEqual(plist["com.apple.security.application-groups"] as? [String], [WatchUsageStore.appGroup], path)
        }
    }

    // MARK: - Store

    func testStoreSavesLoadsAndClears() {
        let name = "meterkat.tests.watch-store." + UUID().uuidString
        let store = WatchUsageStore(suiteName: name)
        defer { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }

        XCTAssertNil(store.load())
        let payload = usage(isSample: true)
        store.save(payload)
        XCTAssertEqual(store.load(), payload)
        // A second reader, as the widget extension is, sees the same payload.
        XCTAssertEqual(WatchUsageStore(suiteName: name).load(), payload)

        // The iPhone ended the sample data: nothing of it stays.
        store.save(nil)
        XCTAssertNil(store.load())
        XCTAssertNil(WatchUsageStore(suiteName: name).load())
    }

    // MARK: - Choosing the limit

    func testLaunchShowsTheNewerOfContextAndSavedPush() {
        let older = WatchUsage(updatedAt: Date(timeIntervalSince1970: 1000), providers: [])
        let newer = WatchUsage(updatedAt: Date(timeIntervalSince1970: 2000), providers: [])
        var sample = newer
        sample.isSample = true
        XCTAssertEqual(WatchUsage.latest(context: older, saved: newer), newer)
        XCTAssertEqual(WatchUsage.latest(context: newer, saved: older), newer)
        XCTAssertEqual(WatchUsage.latest(context: older, saved: sample), older)
        XCTAssertEqual(WatchUsage.latest(context: older, saved: nil), older)
        XCTAssertNil(WatchUsage.latest(context: nil, saved: newer))
    }

    func testComplicationPushesAreHalfAnHourApart() {
        let last = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(ComplicationPush.isDue(last: nil, now: last))
        XCTAssertFalse(ComplicationPush.isDue(last: last, now: last.addingTimeInterval(29 * 60)))
        XCTAssertTrue(ComplicationPush.isDue(last: last, now: last.addingTimeInterval(30 * 60)))
        XCTAssertTrue(ComplicationPush.isDue(last: last, now: last.addingTimeInterval(-60)))
    }

    func testMostUsedAcrossProviders() throws {
        let limit = try XCTUnwrap(resolve(.mostUsed, usage()))
        XCTAssertEqual(limit.provider.id, "copilot")
        XCTAssertEqual(limit.window.id, "monthly")
        XCTAssertEqual(limit.shortName, "Copilot")
    }

    func testMostUsedTieGoesToTheFirst() throws {
        var payload = usage()
        payload.providers.removeAll { $0.id == "copilot" }
        // Claude weekly and OpenAI weekly are both 62%.
        let limit = try XCTUnwrap(resolve(.mostUsed, payload))
        XCTAssertEqual(limit.provider.id, "claude")
        XCTAssertEqual(limit.window.id, "weekly")
    }

    func testMostUsedMovesOnWhenTheWindowResets() throws {
        let payload = usage()
        // Copilot's month resets at 12 days; 13 days on it reads 0% and Claude's weekly (also reset) too.
        let later = in_(13 * 86_400)
        let limit = try XCTUnwrap(resolve(.mostUsed, payload, at: later))
        XCTAssertEqual(limit.window.effectivePercent(at: later), 0)
        // Everything has reset: the first window of the first provider.
        XCTAssertEqual(limit.provider.id, "claude")
        XCTAssertEqual(limit.window.id, "five_hour")
    }

    func testChosenProviderUsesItsMostUsedLimit() throws {
        let limit = try XCTUnwrap(resolve(WatchLimitChoice(provider: .openai, slot: nil), usage()))
        XCTAssertEqual(limit.provider.id, "openai")
        XCTAssertEqual(limit.window.id, "weekly")
    }

    func testChosenProviderAndLimit() throws {
        let limit = try XCTUnwrap(resolve(WatchLimitChoice(provider: .claude, slot: .fiveHour), usage()))
        XCTAssertEqual(limit.window.id, "five_hour")
        XCTAssertEqual(limit.window.percent, 40)
        let fable = try XCTUnwrap(resolve(WatchLimitChoice(provider: .claude, slot: .fable), usage()))
        XCTAssertEqual(fable.window.id, "weekly_fable")
    }

    func testClaudeFiveHourOnAWeeklyOnlyPlanShowsTheWeekly() throws {
        // Claude Ultra: no 5-hour window, and Fable is used more than the weekly. The 5-hour
        // choice shows the weekly, as the Home Screen widget does, not the most-used Fable.
        let ultra = WatchUsage(updatedAt: in_(-60), providers: [
            WatchProvider(id: "claude", name: "Claude", status: "ok", windows: [
                watchWindow("weekly_fable", "Fable", 80, resetsIn: 3 * 86_400),
                watchWindow("weekly", "Weekly", 30, resetsIn: 3 * 86_400)
            ])
        ])
        let limit = try XCTUnwrap(resolve(WatchLimitChoice(provider: .claude, slot: .fiveHour), ultra))
        XCTAssertEqual(limit.window.id, "weekly")
        // A Fable choice still shows Fable; "most used" still picks Fable.
        XCTAssertEqual(try XCTUnwrap(resolve(WatchLimitChoice(provider: .claude, slot: .fable), ultra)).window.id,
                       "weekly_fable")
        XCTAssertEqual(try XCTUnwrap(resolve(WatchLimitChoice(provider: .claude, slot: nil), ultra)).window.id,
                       "weekly_fable")
    }

    func testLimitTheProviderLacksFallsBackToItsMostUsed() throws {
        // Copilot has only a monthly limit, so a 5-hour choice shows that instead of a blank.
        let limit = try XCTUnwrap(resolve(WatchLimitChoice(provider: .copilot, slot: .fiveHour), usage()))
        XCTAssertEqual(limit.window.id, "monthly")
    }

    func testProviderMissingOrWithoutLimitsGivesNothing() {
        XCTAssertNil(resolve(WatchLimitChoice(provider: .gemini, slot: nil), usage()))
        XCTAssertNil(resolve(WatchLimitChoice(provider: .cursor, slot: nil), usage()))
        XCTAssertNil(resolve(.mostUsed, WatchUsage(updatedAt: now, providers: [])))
    }

    func testProviderTheBuildDoesNotKnowStillShowsMostUsed() throws {
        var payload = usage()
        payload.providers.append(WatchProvider(id: "newcomer", name: "Newcomer AI", status: "ok",
                                               windows: [watchWindow("five_hour", "5-hour", 99, resetsIn: 600)]))
        let limit = try XCTUnwrap(resolve(.mostUsed, payload))
        XCTAssertEqual(limit.provider.id, "newcomer")
        XCTAssertEqual(limit.shortName, "Newcomer AI")
    }

    // MARK: - Timeline

    func testEntriesTickEveryFifteenMinutesToTheHorizon() {
        let dates = WatchComplication.entryDates(for: nil, from: now)
        XCTAssertEqual(dates.first, now)
        XCTAssertEqual(dates.count, 1 + Int(WatchComplication.horizon / WatchComplication.tick))
        XCTAssertEqual(dates.last, now.addingTimeInterval(WatchComplication.horizon))
        XCTAssertEqual(dates, dates.sorted())
        XCTAssertEqual(Set(dates).count, dates.count)
        XCTAssertTrue(zip(dates, dates.dropFirst()).allSatisfy { $1.timeIntervalSince($0) == WatchComplication.tick })
    }

    func testEntriesIncludeEachResetInsideTheHorizon() {
        // Claude 5h resets at 2h14m, OpenAI 5h at 1h: both between ticks. Weekly resets are days away.
        let dates = WatchComplication.entryDates(for: usage(), from: now)
        XCTAssertTrue(dates.contains(in_(2 * 3600 + 14 * 60)))
        XCTAssertTrue(dates.contains(in_(3600)))
        XCTAssertFalse(dates.contains(in_(3 * 86_400)))
        XCTAssertEqual(dates, dates.sorted())
    }

    func testEntriesLeaveOutResetsAlreadyPast() {
        var payload = usage()
        payload.providers[0].windows[0].resetsAt = in_(-30)
        let dates = WatchComplication.entryDates(for: payload, from: now)
        XCTAssertFalse(dates.contains(in_(-30)))
        XCTAssertFalse(dates.contains(in_(2 * 3600 + 14 * 60)))
        XCTAssertTrue(dates.allSatisfy { $0 >= now })
    }

    func testEntryAtTheResetShowsReset() throws {
        let payload = usage()
        let reset = in_(2 * 3600 + 14 * 60)
        let before = try XCTUnwrap(resolve(WatchLimitChoice(provider: .claude, slot: .fiveHour), payload, at: reset.addingTimeInterval(-1)))
        let at = try XCTUnwrap(resolve(WatchLimitChoice(provider: .claude, slot: .fiveHour), payload, at: reset))
        XCTAssertEqual(WatchComplication.countdown(before.window, at: reset.addingTimeInterval(-1)), "1m")
        XCTAssertEqual(WatchComplication.countdown(at.window, at: reset), "Reset")
        XCTAssertEqual(at.window.effectivePercent(at: reset), 0)
    }

    func testEntriesIncludeTheMomentTheNumbersGoStale() {
        let payload = usage(updatedAgo: 3600)
        let staleAt = payload.updatedAt.addingTimeInterval(WatchComplication.staleAfter)
        XCTAssertTrue(WatchComplication.entryDates(for: payload, from: now).contains(staleAt))
        XCTAssertFalse(WatchComplication.isStale(payload, at: staleAt.addingTimeInterval(-1)))
        XCTAssertTrue(WatchComplication.isStale(payload, at: staleAt))
    }

    func testRelevanceFollowsTheRingThresholds() {
        XCTAssertEqual(WatchComplication.relevanceScore(percent: 0, isStale: false), 0)
        XCTAssertEqual(WatchComplication.relevanceScore(percent: 40, isStale: false), 10)
        XCTAssertEqual(WatchComplication.relevanceScore(percent: 60, isStale: false), 50)
        XCTAssertEqual(WatchComplication.relevanceScore(percent: 84.9, isStale: false), 50)
        XCTAssertEqual(WatchComplication.relevanceScore(percent: 85, isStale: false), 100)
        XCTAssertEqual(WatchComplication.relevanceScore(percent: 100, isStale: true), 0)
    }

    // MARK: - Text

    func testInlineText() throws {
        let claude = try XCTUnwrap(resolve(WatchLimitChoice(provider: .claude, slot: .fiveHour), usage()))
        XCTAssertEqual(WatchComplication.inlineVariants(limit: claude, choice: .mostUsed, isSample: false, at: now),
                       ["Claude 40% · 2h 14m", "Claude 40%"])
        XCTAssertEqual(WatchComplication.inlineVariants(limit: claude, choice: .mostUsed, isSample: true, at: now),
                       ["Sample Claude 40% · 2h 14m", "Sample Claude 40%", "Sample 40%"])
        // After the reset: 0% and "Reset".
        XCTAssertEqual(WatchComplication.inlineVariants(limit: claude, choice: .mostUsed, isSample: false,
                                                        at: in_(3 * 3600)),
                       ["Claude 0% · Reset", "Claude 0%"])
    }

    func testOverLimitTextUsesTheReportedValue() throws {
        // A 2.8 iPhone sends both: the capped value for gauges and older watches, and the reported one.
        let over = WatchUsage(updatedAt: in_(-60), providers: [
            WatchProvider(id: "claude", name: "Claude", status: "ok", windows: [
                WatchWindow(id: "five_hour", label: "5-hour", percent: 100, resetsAt: in_(3600), reportedPercent: 140)
            ])
        ])
        let limit = try XCTUnwrap(resolve(WatchLimitChoice(provider: .claude, slot: .fiveHour), over))
        XCTAssertEqual(WatchComplication.inlineVariants(limit: limit, choice: .mostUsed, isSample: false, at: now).last,
                       "Claude 140%")
        // Gauges stay capped.
        XCTAssertEqual(limit.window.effectivePercent(at: now), 100)

        // A payload from an older iPhone has no reported value: the capped one shows.
        let old = WatchUsage(updatedAt: in_(-60), providers: [
            WatchProvider(id: "claude", name: "Claude", status: "ok", windows: [
                WatchWindow(id: "five_hour", label: "5-hour", percent: 100, resetsAt: in_(3600))
            ])
        ])
        let oldLimit = try XCTUnwrap(resolve(WatchLimitChoice(provider: .claude, slot: .fiveHour), old))
        XCTAssertEqual(WatchComplication.inlineVariants(limit: oldLimit, choice: .mostUsed, isSample: false, at: now).last,
                       "Claude 100%")
    }

    func testPayloadRoundTripKeepsTheReportedValue() throws {
        let payload = WatchUsage(updatedAt: in_(-60), providers: [
            WatchProvider(id: "claude", name: "Claude", status: "ok", windows: [
                WatchWindow(id: "five_hour", label: "5-hour", percent: 100, resetsAt: in_(3600), reportedPercent: 140),
                WatchWindow(id: "weekly", label: "Weekly", percent: 62, resetsAt: nil, reportedPercent: 62)
            ])
        ])
        let decoded = try JSONDecoder().decode(WatchUsage.self, from: JSONEncoder().encode(payload))
        XCTAssertEqual(decoded, payload)
        XCTAssertEqual(decoded.providers[0].windows.map(\.reportedPercent), [140, 62])
        XCTAssertEqual(decoded.providers[0].windows.map(\.percent), [100, 62])
    }

    func testAbsurdReadingDoesNotTrapTheComplicationText() throws {
        // A number this size is valid JSON, so it can arrive in a payload.
        let json = #"{"updatedAt":0,"providers":[{"id":"claude","name":"Claude","status":"ok","windows":[{"id":"five_hour","label":"5-hour","percent":100,"reportedPercent":1e300}]}]}"#
        let payload = try JSONDecoder().decode(WatchUsage.self, from: Data(json.utf8))
        let limit = try XCTUnwrap(resolve(.mostUsed, payload))
        XCTAssertEqual(WatchComplication.inlineVariants(limit: limit, choice: .mostUsed, isSample: false, at: now).last,
                       "Claude 9999%")
        XCTAssertEqual(WatchComplication.spokenSummary(limit, at: now), "Claude, 5-hour limit, 9999 percent used")
        XCTAssertEqual(limit.window.effectivePercent(at: now), 100)
    }

    func testPayloadDecodesWithoutTheReportedField() throws {
        let json = #"{"id":"five_hour","label":"5-hour","percent":42}"#
        let window = try JSONDecoder().decode(WatchWindow.self, from: Data(json.utf8))
        XCTAssertNil(window.reportedPercent)
        XCTAssertEqual(window.shownPercent, 42)
    }

    func testInlineTextWithoutData() {
        XCTAssertEqual(WatchComplication.inlineVariants(limit: nil, choice: .mostUsed, isSample: false, at: now),
                       ["Open Meterkat on iPhone"])
        XCTAssertEqual(WatchComplication.inlineVariants(limit: nil, choice: WatchLimitChoice(provider: .gemini, slot: nil),
                                                        isSample: false, at: now),
                       ["Gemini: no data"])
    }

    func testShortLabelsAndCountdowns() throws {
        let claude = try XCTUnwrap(usage().snapshot.provider(.claude))
        XCTAssertEqual(claude.windows.map { WidgetText.shortLabel($0) }, ["5h", "Week", "Fable"])
        XCTAssertEqual(claude.windows.map { WidgetText.tinyLabel($0) }, ["5h", "Wk", "Fable"])
        XCTAssertEqual(WidgetText.countdown(claude.windows[0], at: now), "2h 14m")
        XCTAssertEqual(WidgetText.countdown(claude.windows[1], at: now), "3d 0h")
        XCTAssertEqual(WidgetText.countdown(claude.windows[0], at: in_(3 * 3600)), "Reset")
        XCTAssertEqual(WidgetText.countdown(window(percent: 1, resetsAt: nil), at: now), "—")
    }

    func testSpokenSummary() throws {
        let limit = try XCTUnwrap(resolve(WatchLimitChoice(provider: .claude, slot: .weekly), usage()))
        XCTAssertEqual(WatchComplication.spokenSummary(limit, at: now), "Claude, weekly limit, 62 percent used, resets in 3 days")
    }

    func testDemoDataGivesAnInterestingDefault() throws {
        // What the "Try with sample data" demo puts on the complication by default.
        let demo = WatchUsage(snapshot: DemoData.snapshot(now: now), isSample: true, now: now)
        let limit = try XCTUnwrap(resolve(.mostUsed, demo))
        XCTAssertEqual(limit.provider.id, "claude")
        XCTAssertEqual(limit.window.id, "weekly")
        XCTAssertEqual(limit.window.percent, 75)
    }
}
