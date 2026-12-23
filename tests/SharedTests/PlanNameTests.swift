import XCTest

/// `planName` (companion 2.5.18+) and plans without a 5-hour window (Claude Ultra, Codex Pro).
final class PlanNameTests: XCTestCase {
    private func decodeProvider(_ fields: String) throws -> ProviderUsage {
        try decodeUsage(ProviderUsage.self, """
        {"id": "claude", "name": "Claude", \(fields) "account": null, "status": "ok", "error": null,
         "fetchedAt": null, "windows": []}
        """)
    }

    func testDecodesPlanNameNextToPlan() throws {
        let usage = try decodeProvider(#""plan": "max", "planName": "Ultra","#)
        XCTAssertEqual(usage.plan, "max")
        XCTAssertEqual(usage.planName, "Ultra")
        XCTAssertEqual(usage.planLabel, "Ultra")
    }

    func testOlderCompanionWithoutPlanNameKeepsTheOldLabel() throws {
        let usage = try decodeProvider(#""plan": "max","#)
        XCTAssertNil(usage.planName)
        XCTAssertEqual(usage.planLabel, "Max")
        XCTAssertEqual(try decodeProvider(#""plan": "pro+","#).planLabel, "Pro+")
    }

    func testPlanNameIsShownAsWritten() throws {
        XCTAssertEqual(try decodeProvider(#""plan": "promax", "planName": "Pro Max","#).planLabel, "Pro Max")
        XCTAssertEqual(try decodeProvider(#""plan": "self_serve_business_usage_based", "planName": "Business (usage-based)","#).planLabel,
                       "Business (usage-based)")
    }

    func testEmptyValuesGiveNoLabel() throws {
        XCTAssertNil(try decodeProvider(#""plan": null,"#).planLabel)
        XCTAssertNil(try decodeProvider(#""plan": "","#).planLabel)
        XCTAssertEqual(try decodeProvider(#""plan": "max", "planName": " ","#).planLabel, "Max")
    }

    func testPlanNameRoundTrips() throws {
        var usage = provider()
        usage.plan = "max"
        usage.planName = "Ultra"
        let data = try JSONEncoder.usage.encode(usage)
        XCTAssertEqual(try JSONDecoder.usage.decode(ProviderUsage.self, from: data).planName, "Ultra")
    }

    // MARK: Headline window

    private let session = window(percent: 10, resetsAt: nil)
    private let weekly = window(id: "weekly", kind: "weekly", label: "Weekly", percent: 20, resetsAt: nil,
                                windowSeconds: 604_800)
    private let fable = window(id: "weekly_fable", kind: "model", label: "Fable", percent: 90, resetsAt: nil,
                               windowSeconds: 604_800)

    func testHeadlineIsTheSessionWhenThePlanHasOne() {
        XCTAssertEqual(WidgetText.headline(of: provider(windows: [fable, weekly, session]))?.id, "five_hour")
    }

    func testHeadlineIsTheWeeklyOnAWeeklyOnlyPlan() {
        // Claude Ultra: weekly and a model window, whatever order the companion sends them in.
        XCTAssertEqual(WidgetText.headline(of: provider(windows: [fable, weekly]))?.id, "weekly")
        // Codex Pro: one weekly window.
        XCTAssertEqual(WidgetText.headline(of: provider(id: "openai", windows: [weekly]))?.id, "weekly")
        XCTAssertNil(WidgetText.headline(of: provider(windows: [])))
        XCTAssertNil(WidgetText.headline(of: nil))
    }

    func testAFullLimitIsNeverTheHiddenOne() {
        func limits(_ percents: Double...) -> [UsageWindow] {
            percents.enumerated().map { window(id: "\($0.offset)", percent: $0.element, resetsAt: nil) }
        }
        func shown(_ windows: [UsageWindow], _ count: Int) -> [String] {
            WidgetText.rows(windows, count: count, at: Date()).map(\.id)
        }
        XCTAssertEqual(shown(limits(10, 20, 30, 40), 3), ["0", "1", "2"])
        XCTAssertEqual(shown(limits(10, 20, 30, 89.9, 90), 3), ["0", "1", "4"])
        XCTAssertEqual(shown(limits(95, 20, 30, 100, 90), 3), ["0", "3", "4"])
        XCTAssertEqual(shown(limits(95, 96, 97, 100), 3), ["0", "1", "2"])
        XCTAssertEqual(shown(limits(10, 100), 0), [])
        XCTAssertEqual(shown(limits(10), 3), ["0"])
    }

    func testWeeklyOnlyPlanListsNoFiveHourWindow() {
        let ultra = provider(windows: [fable, weekly])
        XCTAssertEqual(WidgetText.windows(of: ultra).map(\.id), ["weekly", "weekly_fable"])
        XCTAssertNil(ultra.window(.fiveHour))
    }

    func testWatchPayloadPutsTheHeadlineFirst() {
        let snapshot = UsageSnapshot(generatedAt: referenceNow, host: nil, companionVersion: nil,
                                     providers: [provider(windows: [fable, weekly])])
        let payload = WatchUsage(snapshot: snapshot, now: referenceNow)
        XCTAssertEqual(payload.providers.first?.windows.map(\.id), ["weekly", "weekly_fable"])
    }
}
