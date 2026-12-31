import XCTest

/// The words the 2026 widgets, Watch screens and complications draw.
final class WidgetRedesignTests: XCTestCase {
    private let now = referenceNow

    private func in_(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(seconds) }

    // MARK: Widget text

    func testValueSuffix() {
        XCTAssertEqual(WidgetText.valueSuffix(.used), "used")
        XCTAssertEqual(WidgetText.valueSuffix(.remaining), "left")
    }

    func testValueShowsOverTheLimitHonestlyAndRemainingNeverGoesNegative() {
        let over = window(percent: 112, resetsAt: in_(3600))
        XCTAssertEqual(WidgetText.value(over, mode: .used, at: now), "112%")
        XCTAssertEqual(WidgetText.value(over, mode: .remaining, at: now), "0%")
        let normal = window(percent: 42, resetsAt: in_(3600))
        XCTAssertEqual(WidgetText.value(normal, mode: .used, at: now), "42%")
        XCTAssertEqual(WidgetText.value(normal, mode: .remaining, at: now), "58%")
    }

    func testValueIsZeroOnceTheWindowHasReset() {
        let reset = window(percent: 90, resetsAt: in_(-60))
        XCTAssertEqual(WidgetText.value(reset, mode: .used, at: now), "0%")
        XCTAssertEqual(WidgetText.value(reset, mode: .remaining, at: now), "100%")
    }

    func testWindowNamesAndProviderWindow() {
        let weekly = window(id: "weekly", kind: "weekly", label: "Weekly", percent: 1, resetsAt: nil)
        let fable = window(id: "weekly_fable", kind: "model", label: "Fable", percent: 1, resetsAt: nil)
        let session = window(percent: 1, resetsAt: nil)
        XCTAssertEqual(WidgetText.windowName(session, providerID: .claude), "5-hour limit")
        XCTAssertEqual(WidgetText.windowName(weekly, providerID: .claude), "Weekly limit")
        XCTAssertEqual(WidgetText.windowName(fable, providerID: .claude), "Fable weekly")
        XCTAssertEqual(WidgetText.providerWindow(.claude, usage: nil, window: session), "Claude · 5-hour limit")
    }

    func testCacheAge() {
        XCTAssertEqual(WidgetText.cacheAge(since: in_(-20), now: now), "Cached · just now")
        XCTAssertEqual(WidgetText.cacheAge(since: in_(-12 * 60), now: now), "Cached · 12 min ago")
        XCTAssertEqual(WidgetText.cacheAge(since: in_(-3 * 3600 - 10), now: now), "Cached · 3 hr ago")
        XCTAssertEqual(WidgetText.cacheAge(since: in_(-3 * 86_400), now: now), "Cached · 3 d ago")
        // A clock that ran backwards never prints a negative age.
        XCTAssertEqual(WidgetText.cacheAge(since: in_(60), now: now), "Cached · just now")
    }

    func testResetAndCache() {
        let resets = window(percent: 1, resetsAt: in_(2 * 3600 + 600))
        let none = window(percent: 1, resetsAt: nil)
        XCTAssertEqual(WidgetText.resetAndCache(resets, generatedAt: in_(-600), isStale: true, now: now), "Resets in 2h 10m · cached")
        XCTAssertEqual(WidgetText.resetAndCache(resets, generatedAt: in_(-600), isStale: false, now: now), "Resets in 2h 10m")
        XCTAssertEqual(WidgetText.resetAndCache(none, generatedAt: in_(-600), isStale: true, now: now), "Cached · 10 min ago")
        XCTAssertEqual(WidgetText.resetAndCache(none, generatedAt: in_(-600), isStale: false, now: now), "No reset time")
    }

    func testAPassedResetStillSaysTheReadingIsCached() {
        let passed = window(percent: 1, resetsAt: in_(-60))
        XCTAssertTrue(WidgetText.resetAndCache(passed, generatedAt: in_(-600), isStale: true, now: now).hasSuffix(" · cached"))
    }

    /// One reading per provider: its id, age in seconds, and whether the companion re-served it.
    private func readings(_ ages: [(String, TimeInterval, stale: Bool)]) -> UsageSnapshot {
        UsageSnapshot(generatedAt: now, host: nil, companionVersion: nil, providers: ages.map { id, age, stale in
            var usage = provider(id: id, windows: [window(percent: 10, resetsAt: in_(3600))], stale: stale)
            usage.fetchedAt = in_(-age)
            return usage
        })
    }

    func testOnlyTheProviderWithAnOldReadingIsCached() {
        let snapshot = readings([("claude", 60, stale: false), ("gemini", 3 * 86_400, stale: true)])
        XCTAssertNil(WidgetText.cachedAt([snapshot.provider(.claude)], snapshot: snapshot, isStale: false))
        XCTAssertEqual(WidgetText.cachedAt([snapshot.provider(.gemini)], snapshot: snapshot, isStale: false), in_(-3 * 86_400))
        // Nothing could be fetched: every reading is cached, each as old as it is.
        XCTAssertEqual(WidgetText.cachedAt([snapshot.provider(.claude)], snapshot: snapshot, isStale: true), in_(-60))
        // A provider that isn't in the snapshot has no reading to mark.
        XCTAssertNil(WidgetText.cachedAt([snapshot.provider(.openai)], snapshot: snapshot, isStale: true))
        XCTAssertNil(WidgetText.cachedAt([nil], snapshot: nil, isStale: true))
    }

    func testAReadingFromAComputerThatDidNotAnswerIsCached() {
        var snapshot = readings([("claude", 60, stale: false)])
        snapshot.providers[0].sourceIsStale = true
        XCTAssertEqual(WidgetText.cachedAt([snapshot.provider(.claude)], snapshot: snapshot, isStale: false), in_(-60))
    }

    func testCacheLineNamesWhatIsOld() {
        func line(_ snapshot: UsageSnapshot, whole: Bool = false) -> String? {
            WidgetText.cacheLine([.claude, .openai, .gemini, .bailian].compactMap { id in snapshot.provider(id).map { WidgetAccount(provider: id, usage: $0) } }, snapshot: snapshot, isStale: whole, now: now)
        }
        let expired = readings([("claude", 60, stale: false), ("gemini", 3 * 86_400, stale: true)])
        XCTAssertEqual(line(expired), "Gemini cached · 3 d ago")
        // Offline as well: Claude's reading isn't three days old.
        XCTAssertEqual(line(expired, whole: true), "Cached · up to 3 d ago")
        XCTAssertEqual(line(readings([("claude", 720, stale: false), ("gemini", 720, stale: false)]), whole: true),
                       "Cached · 12 min ago")
        XCTAssertEqual(line(readings([("claude", 60, stale: false), ("openai", 720, stale: true), ("gemini", 7200, stale: true)])),
                       "2 cached · up to 2 hr ago")
        XCTAssertEqual(line(readings([("claude", 60, stale: false), ("bailian", 720, stale: true)])), "1 cached · 12 min ago")
        XCTAssertNil(line(readings([("claude", 60, stale: false)])))
        // A provider without limits has no reading to call cached.
        var empty = expired
        empty.providers[1].windows = []
        XCTAssertNil(line(empty))
    }

    func testLeadingIncludesAWeeklyLimitNearItsCap() throws {
        let snapshot = UsageSnapshot(generatedAt: now, host: nil, companionVersion: nil, providers: [
            provider(id: "claude", windows: [window(percent: 42, resetsAt: in_(3600))]),
            provider(id: "openai", windows: [window(percent: 61, resetsAt: in_(3600)),
                                             window(id: "weekly", kind: "weekly", label: "Weekly", percent: 99, resetsAt: in_(86_400))]),
            provider(id: "gemini", windows: [])
        ])
        let lead = try XCTUnwrap(WidgetText.leading(snapshot: snapshot, settings: UsageSettings(), at: now))
        XCTAssertEqual(lead.account.provider, .openai)
        XCTAssertEqual(lead.window.id, "weekly")
    }

    func testOverviewAndSummaryKeepAnUrgentModelLimit() {
        let ordinary = ["five_hour", "weekly", "monthly"].map { window(id: $0, percent: 40, resetsAt: in_(3600)) }
        let model = window(id: "custom_model", kind: "other", percent: 90, resetsAt: in_(3600))
        let usage = provider(id: "claude", windows: ordinary + [model])
        XCTAssertEqual(WidgetText.overviewWindow(of: usage, at: now)?.id, model.id)
        XCTAssertEqual(WidgetText.rows(WidgetText.windows(of: usage), count: 3, at: now).map(\.id),
                       ["five_hour", "weekly", model.id])
    }

    func testLeadingTieGoesToTheFirstAndSkipsTurnedOffProviders() throws {
        let snapshot = UsageSnapshot(generatedAt: now, host: nil, companionVersion: nil, providers: [
            provider(id: "claude", windows: [window(percent: 30, resetsAt: in_(3600))]),
            provider(id: "openai", windows: [window(percent: 30, resetsAt: in_(3600))])
        ])
        XCTAssertEqual(WidgetText.leading(snapshot: snapshot, settings: UsageSettings(), at: now)?.account.provider, .claude)
        var settings = UsageSettings()
        settings[.claude] = { var p = ProviderSettings(); p.enabled = false; return p }()
        XCTAssertEqual(WidgetText.leading(snapshot: snapshot, settings: settings, at: now)?.account.provider, .openai)
        XCTAssertNil(WidgetText.leading(snapshot: nil, settings: UsageSettings(), at: now))
    }

    func testSpokenWidgetSummary() {
        let weekly = window(id: "weekly", kind: "weekly", label: "Weekly", percent: 68, resetsAt: in_(3 * 86_400 + 5 * 3600))
        let text = WidgetText.spoken(provider: "Claude", window: weekly, title: "Weekly limit", mode: .remaining,
                                     generatedAt: in_(-600), isStale: true, now: now)
        XCTAssertEqual(text, "Claude, weekly limit, 32 percent remaining, resets in 3 days, cached 10 minutes ago")
    }

    // MARK: Watch text

    private func watchWindow(_ id: String = "five_hour", label: String = "5-hour", percent: Double = 42,
                             resetsAt: Date? = nil) -> WatchWindow {
        WatchWindow(id: id, label: label, percent: percent, resetsAt: resetsAt)
    }

    func testWatchStatus() {
        XCTAssertEqual(WatchText.status(updatedAt: in_(-10), isSample: false, now: now), "Synced just now")
        XCTAssertEqual(WatchText.status(updatedAt: in_(-4 * 60), isSample: false, now: now), "Synced 4 min ago")
        XCTAssertEqual(WatchText.status(updatedAt: in_(-5 * 3600), isSample: false, now: now), "Synced 5 hr ago")
        XCTAssertEqual(WatchText.status(updatedAt: in_(-2 * 86_400), isSample: false, now: now), "Synced 2 d ago")
        XCTAssertEqual(WatchText.status(updatedAt: in_(-10), isSample: true, now: now), "Sample data")
    }

    func testWatchValueAndReset() {
        XCTAssertEqual(WatchText.value(watchWindow(percent: 41.6), now: now), "42%")
        XCTAssertEqual(WatchText.value(watchWindow(percent: 112), now: now), "112%")
        XCTAssertEqual(WatchText.value(watchWindow(percent: 90, resetsAt: in_(-1)), now: now), "0%")
        XCTAssertEqual(WatchText.resetLine(watchWindow(resetsAt: in_(2 * 3600 + 600)), now: now), "Resets in 2h 10m")
        XCTAssertEqual(WatchText.resetLine(watchWindow(resetsAt: in_(-1)), now: now), "Reset")
        XCTAssertEqual(WatchText.resetLine(watchWindow(), now: now), "No reset time")
        XCTAssertEqual(WatchText.countdown(to: in_(3 * 86_400 + 4 * 3600), from: now), "3d 4h")
        XCTAssertEqual(WatchText.countdown(to: in_(20), from: now), "1m")
    }

    private func overWindow(_ reported: Double, resetsAt: Date? = nil) -> WatchWindow {
        WatchWindow(id: "five_hour", label: "5-hour", percent: 100, resetsAt: resetsAt, reportedPercent: reported)
    }

    func testWatchPercentAndValueOverTheLimit() {
        for (reported, text) in [(100.4, "100%"), (101.0, "101%"), (140.0, "140%"), (1250.6, "1251%")] {
            XCTAssertEqual(WatchText.percent(overWindow(reported), now: now), reported)
            XCTAssertEqual(WatchText.value(overWindow(reported), now: now), text)
        }
        XCTAssertEqual(WatchText.value(overWindow(140, resetsAt: in_(-1)), now: now), "0%")
    }

    func testWatchPercentAndValueClampBadReadings() {
        let cases: [(Double, Double, String)] = [
            (1e300, 9999, "9999%"), (.greatestFiniteMagnitude, 9999, "9999%"), (.infinity, 9999, "9999%"),
            (-.infinity, 0, "0%"), (-1e300, 0, "0%"), (.nan, 0, "0%"), (.signalingNaN, 0, "0%")
        ]
        let provider = WatchProvider(id: "claude", name: "Claude", status: "ok", windows: [])
        for (reading, percent, text) in cases {
            // A bad reported value, and a bad `percent` from a payload with no reported one.
            for window in [overWindow(reading), watchWindow(percent: reading)] {
                XCTAssertEqual(WatchText.percent(window, now: now), percent, "\(reading)")
                XCTAssertEqual(WatchText.value(window, now: now), text, "\(reading)")
                XCTAssertEqual(WatchText.spokenSummary(provider: provider, window: window, now: now),
                               "Claude, 5-hour limit, \(text.dropLast()) percent used", "\(reading)")
            }
        }
    }

    func testWatchLabelsMatchTheWidgets() {
        // The Watch can't link WidgetText, so a test keeps its short labels in step.
        let ids: [(String, String, String)] = [("five_hour", "5-hour", "5h"), ("weekly", "Weekly", "Week"),
                                               ("monthly", "Monthly", "Month"), ("daily", "Daily", "Day"),
                                               ("key_limit", "Key credit limit", "Key limit")]
        for (id, label, short) in ids {
            let w = window(id: id, kind: WatchComplication.kind(ofWindow: id), label: label, percent: 1, resetsAt: nil)
            XCTAssertEqual(WatchText.shortLabel(watchWindow(id, label: label)), short)
            XCTAssertEqual(WatchText.shortLabel(watchWindow(id, label: label)), WidgetText.shortLabel(w))
        }
        XCTAssertEqual(WatchText.shortLabel(watchWindow("weekly_fable", label: "Fable")), "Fable")
        XCTAssertEqual(WatchText.windowName(watchWindow("weekly_fable", label: "Fable")), "Fable weekly")
        XCTAssertEqual(WatchText.windowName(watchWindow("daily_gemini-2.5-pro", label: "2.5 Pro")), "2.5 Pro daily")
        XCTAssertEqual(WatchText.windowName(watchWindow("weekly", label: "Weekly")), "Weekly limit")
    }

    func testWatchSpokenSummary() {
        let provider = WatchProvider(id: "claude", name: "Claude", status: "ok", windows: [])
        let w = watchWindow(resetsAt: in_(2 * 3600 + 14 * 60))
        XCTAssertEqual(WatchText.spokenSummary(provider: provider, window: w, now: now),
                       "Claude, 5-hour limit, 42 percent used, resets in 2 hours 14 minutes")
        let fable = watchWindow("weekly_fable", label: "Fable", percent: 7, resetsAt: in_(-1))
        XCTAssertEqual(WatchText.spokenSummary(provider: provider, window: fable, now: now),
                       "Claude, Fable weekly, 0 percent used, has reset")
    }
}
