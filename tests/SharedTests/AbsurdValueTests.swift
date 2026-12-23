import XCTest

/// Dates and readings from another device can be any number, and `Int(_:)` traps on
/// NaN, infinity and anything out of range. Every formatter on those paths holds the
/// value to a safe range first, and shows normal values as before.
final class AbsurdValueTests: XCTestCase {
    private let now = referenceNow

    private let hugePast = Date(timeIntervalSinceReferenceDate: -1e300)
    private let hugeFuture = Date(timeIntervalSinceReferenceDate: 1e300)
    private let notADate = Date(timeIntervalSinceReferenceDate: .nan)
    private let endlessPast = Date(timeIntervalSinceReferenceDate: -.infinity)
    private let endlessFuture = Date(timeIntervalSinceReferenceDate: .infinity)

    private func in_(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(seconds) }

    private func watchWindow(resetsAt: Date?) -> WatchWindow {
        WatchWindow(id: "five_hour", label: "5-hour", percent: 40, resetsAt: resetsAt)
    }

    private let claude = WatchProvider(id: "claude", name: "Claude", status: "ok", windows: [])

    // MARK: - Age and pace

    func testAge() {
        func age(_ seconds: TimeInterval) -> String { Freshness.age(since: in_(-seconds), now: now) }
        XCTAssertEqual(age(-30), "just now")
        XCTAssertEqual(age(59), "just now")
        XCTAssertEqual(age(60), "1 min ago")
        XCTAssertEqual(age(3_599), "59 min ago")
        XCTAssertEqual(age(3_600), "1 hr ago")
        XCTAssertEqual(age(47 * 3_600), "47 hr ago")
        XCTAssertEqual(age(48 * 3_600), "2 days ago")
        XCTAssertEqual(Freshness.age(since: hugePast, now: now), "3650 days ago")
        XCTAssertEqual(Freshness.age(since: hugeFuture, now: now), "just now")
        XCTAssertEqual(Freshness.age(since: notADate, now: now), "just now")
    }

    func testPaceHeadlineStopsWhereEveryOtherPercentageDoes() {
        XCTAssertEqual(PaceHint.headline(delta: 12.4), "12 points ahead of even pace")
        XCTAssertEqual(PaceHint.headline(delta: -12.4), "12 points under even pace")
        XCTAssertEqual(PaceHint.headline(delta: 5), "On even pace")
        XCTAssertEqual(PaceHint.headline(delta: 1e300), "9999 points ahead of even pace")
        XCTAssertEqual(PaceHint.headline(delta: -.infinity), "9999 points under even pace")
        XCTAssertEqual(PaceHint.headline(delta: .nan), "On even pace")
    }

    // MARK: - Watch app text

    func testWatchStatusWithAbsurdSyncDates() {
        func status(_ updatedAt: Date) -> String {
            WatchText.status(updatedAt: updatedAt, isSample: false, now: now)
        }
        XCTAssertEqual(status(hugePast), "Synced 3650 d ago")
        XCTAssertEqual(status(endlessPast), "Synced 3650 d ago")
        XCTAssertEqual(status(hugeFuture), "Synced just now")
        XCTAssertEqual(status(endlessFuture), "Synced just now")
        XCTAssertEqual(status(notADate), "Synced just now")
    }

    func testWatchCountdownAndResetLineWithAbsurdResetDates() {
        XCTAssertEqual(WatchText.countdown(to: hugeFuture, from: now), "3650d 0h")
        XCTAssertEqual(WatchText.countdown(to: endlessFuture, from: now), "3650d 0h")
        XCTAssertEqual(WatchText.countdown(to: hugePast, from: now), "1m")
        XCTAssertEqual(WatchText.countdown(to: endlessPast, from: now), "1m")
        XCTAssertEqual(WatchText.countdown(to: notADate, from: now), "1m")
        XCTAssertEqual(WatchText.resetLine(watchWindow(resetsAt: hugeFuture), now: now), "Resets in 3650d 0h")
        XCTAssertEqual(WatchText.resetLine(watchWindow(resetsAt: hugePast), now: now), "Reset")
        XCTAssertEqual(WatchText.resetLine(watchWindow(resetsAt: notADate), now: now), "Resets in 1m")
    }

    func testWatchSpokenTextWithAbsurdResetDates() {
        func spoken(_ reset: Date) -> String {
            WatchText.spokenSummary(provider: claude, window: watchWindow(resetsAt: reset), now: now)
        }
        XCTAssertEqual(spoken(hugeFuture), "Claude, 5-hour limit, 40 percent used, resets in 3650 days")
        XCTAssertEqual(spoken(hugePast), "Claude, 5-hour limit, 0 percent used, has reset")
        XCTAssertEqual(spoken(notADate), "Claude, 5-hour limit, 40 percent used, resets in 1 minute")
        XCTAssertEqual(WatchText.spokenDuration(1e300), "3650 days")
        XCTAssertEqual(WatchText.spokenDuration(.infinity), "3650 days")
        XCTAssertEqual(WatchText.spokenDuration(-1e300), "1 minute")
        XCTAssertEqual(WatchText.spokenDuration(.nan), "1 minute")
    }

    // MARK: - Complications

    private func decoded(updatedAt: String, resetsAt: String) throws -> WatchUsage {
        // Numbers this size are valid JSON, so they can arrive in a payload.
        let json = #"{"updatedAt":\#(updatedAt),"providers":[{"id":"claude","name":"Claude","status":"ok","windows":[{"id":"five_hour","label":"5-hour","percent":40,"resetsAt":\#(resetsAt)}]}]}"#
        return try JSONDecoder().decode(WatchUsage.self, from: Data(json.utf8))
    }

    func testDecodedPayloadWithAHugeFutureReset() throws {
        let payload = try decoded(updatedAt: "-1e300", resetsAt: "1e300")
        let limit = try XCTUnwrap(WatchComplication.resolve(.mostUsed, in: payload.snapshot, at: now))
        XCTAssertEqual(WatchComplication.inlineVariants(limit: limit, choice: .mostUsed, isSample: false, at: now),
                       ["Claude 40% · 3650d 0h", "Claude 40%"])
        XCTAssertEqual(WatchComplication.countdown(limit.window, at: now), "3650d 0h")
        XCTAssertEqual(WatchComplication.spokenSummary(limit, at: now),
                       "Claude, 5-hour limit, 40 percent used, resets in 3650 days")
        XCTAssertTrue(WatchComplication.isStale(payload, at: now))
        XCTAssertEqual(WatchComplication.entryDates(for: payload, from: now),
                       WatchComplication.entryDates(for: nil, from: now))
        XCTAssertEqual(WatchText.status(updatedAt: payload.updatedAt, isSample: false, now: now), "Synced 3650 d ago")
    }

    func testDecodedPayloadWithAHugePastReset() throws {
        let payload = try decoded(updatedAt: "1e300", resetsAt: "-1e300")
        let limit = try XCTUnwrap(WatchComplication.resolve(.mostUsed, in: payload.snapshot, at: now))
        XCTAssertEqual(WatchComplication.inlineVariants(limit: limit, choice: .mostUsed, isSample: false, at: now),
                       ["Claude 0% · Reset", "Claude 0%"])
        XCTAssertEqual(WatchComplication.spokenSummary(limit, at: now), "Claude, 5-hour limit, 0 percent used, has reset")
        XCTAssertFalse(WatchComplication.isStale(payload, at: now))
        XCTAssertEqual(WatchText.status(updatedAt: payload.updatedAt, isSample: false, now: now), "Synced just now")
    }

    // MARK: - Shared formatters

    func testSharedCountdownsWithAbsurdDates() {
        XCTAssertEqual(UsageFormat.countdown(to: hugeFuture, from: now), "3650d 0h")
        XCTAssertEqual(UsageFormat.countdown(to: hugePast, from: now), "1m")
        XCTAssertEqual(UsageFormat.countdown(to: notADate, from: now), "1m")
        XCTAssertEqual(UsageFormat.longCountdown(to: hugeFuture, from: now), "3650 days 0 hr")
        XCTAssertEqual(UsageFormat.longCountdown(to: hugePast, from: now), "1 min")
        XCTAssertEqual(UsageFormat.longCountdown(to: notADate, from: now), "1 min")
        XCTAssertEqual(UsageGraphText.spokenDuration(1e300), "3650 days")
        XCTAssertEqual(UsageGraphText.spokenDuration(-1e300), "1 minute")
        XCTAssertEqual(UsageGraphText.spokenDuration(.nan), "1 minute")
    }

    func testPercentWithAbsurdReadings() {
        XCTAssertEqual(UsageFormat.percent(1e300), "9999%")
        XCTAssertEqual(UsageFormat.percent(.infinity), "9999%")
        XCTAssertEqual(UsageFormat.percent(-1e300), "-9999%")
        XCTAssertEqual(UsageFormat.percent(-.infinity), "-9999%")
        XCTAssertEqual(UsageFormat.percent(.nan), "0%")
    }

    func testSpokenValueWithAbsurdReadings() {
        func used(_ value: Double) -> String { UsageGraphText.spokenValue(usedPercent: value, mode: .used) }
        func left(_ value: Double) -> String { UsageGraphText.spokenValue(usedPercent: value, mode: .remaining) }
        XCTAssertEqual(used(1e300), "9999 percent used")
        XCTAssertEqual(used(.infinity), "9999 percent used")
        XCTAssertEqual(used(-.infinity), "0 percent used")
        XCTAssertEqual(used(.nan), "0 percent used")
        XCTAssertEqual(left(1e300), "0 percent remaining")
        XCTAssertEqual(left(-1e300), "100 percent remaining")
        XCTAssertEqual(left(.nan), "100 percent remaining")
    }

    // MARK: - Cache age, projection text, whole numbers

    func testSafeNumberIntWithAbsurdValues() {
        XCTAssertEqual(SafeNumber.int(1e300), 1_000_000_000_000_000)
        XCTAssertEqual(SafeNumber.int(.infinity), 1_000_000_000_000_000)
        XCTAssertEqual(SafeNumber.int(-1e300), -1_000_000_000_000_000)
        XCTAssertEqual(SafeNumber.int(-.infinity), -1_000_000_000_000_000)
        XCTAssertEqual(SafeNumber.int(.nan), 0)
        XCTAssertEqual(SafeNumber.limited(1e300), SafeNumber.maxSeconds)
        XCTAssertEqual(SafeNumber.limited(-.infinity), -SafeNumber.maxSeconds)
        XCTAssertEqual(SafeNumber.limited(.nan), 0)
    }

    func testCacheAgeWithAbsurdDates() {
        XCTAssertEqual(WidgetText.cacheAge(since: hugePast, now: now), "Cached · 3650 d ago")
        XCTAssertEqual(WidgetText.cacheAge(since: endlessPast, now: now), "Cached · 3650 d ago")
        XCTAssertEqual(WidgetText.cacheAge(since: hugeFuture, now: now), "Cached · just now")
        XCTAssertEqual(WidgetText.cacheAge(since: endlessFuture, now: now), "Cached · just now")
        XCTAssertEqual(WidgetText.cacheAge(since: notADate, now: now), "Cached · just now")
    }

    private func projection(runsOutAt: Date, resetsAt: Date) -> UsageProjection {
        UsageProjection(current: 40, now: now, resetsAt: resetsAt, ratePerHour: 5, projectedAtReset: 120,
                        runsOutAt: runsOutAt, basis: .windowAverage)
    }

    func testLeadBeforeResetWithAbsurdDates() {
        func lead(runsOutAt: Date, resetsAt: Date) -> String? {
            projection(runsOutAt: runsOutAt, resetsAt: resetsAt).leadBeforeResetText
        }
        XCTAssertEqual(lead(runsOutAt: now, resetsAt: hugeFuture), "3650 days before it resets")
        XCTAssertEqual(lead(runsOutAt: now, resetsAt: endlessFuture), "3650 days before it resets")
        XCTAssertEqual(lead(runsOutAt: hugePast, resetsAt: now), "3650 days before it resets")
        XCTAssertEqual(lead(runsOutAt: endlessPast, resetsAt: endlessFuture), "3650 days before it resets")
        XCTAssertEqual(lead(runsOutAt: hugeFuture, resetsAt: now), "1 min before it resets")
        XCTAssertEqual(lead(runsOutAt: now, resetsAt: notADate), "1 min before it resets")
        XCTAssertEqual(lead(runsOutAt: notADate, resetsAt: now), "1 min before it resets")
        // The banner and the sheet's outlook build on it, and a far run-out date reaches them too.
        XCTAssertNotNil(projection(runsOutAt: now, resetsAt: hugeFuture).detailOutlook(windowSeconds: nil))
    }

    func testBudgetPointsTextWithAbsurdValues() {
        func text(_ points: Double) -> String { UsageProjection.Budget(points: points, unit: .day).pointsText }
        XCTAssertEqual(text(1e300), "1000000000000000")
        XCTAssertEqual(text(.infinity), "1000000000000000")
        XCTAssertEqual(text(-1e300), "-1000000000000000")
        XCTAssertEqual(text(-.infinity), "-1000000000000000")
        XCTAssertEqual(UsageProjection.Budget(points: .infinity, unit: .hour).statText, "1000000000000000 pts / hr")
    }

    func testBasisDescriptionWithAbsurdTrendMinutes() {
        func text(_ minutes: Double) -> String {
            UsageProjection(current: 40, now: now, resetsAt: in_(3600), ratePerHour: 5, projectedAtReset: 60,
                            runsOutAt: nil, basis: .recentTrend(minutes: minutes)).basisDescription
        }
        XCTAssertEqual(text(1e300), "Projection from the last 1000000000000000 hr")
        XCTAssertEqual(text(.infinity), "Projection from the last 1000000000000000 hr")
        XCTAssertEqual(text(-1e300), "Projection from the last -1000000000000000 min")
        XCTAssertEqual(text(-.infinity), "Projection from the last -1000000000000000 min")
        XCTAssertEqual(text(.nan), "Projection from the last 0 min")
    }

    // MARK: - Normal values

    func testNormalValuesAreUnchanged() {
        XCTAssertEqual(UsageFormat.percent(42.5), "43%")
        XCTAssertEqual(UsageFormat.percent(112), "112%")
        XCTAssertEqual(UsageFormat.percent(9999), "9999%")
        XCTAssertEqual(UsageFormat.percent(-3), "-3%")
        XCTAssertEqual(UsageGraphText.spokenValue(usedPercent: 112, mode: .used), "112 percent used")
        XCTAssertEqual(UsageGraphText.spokenValue(usedPercent: 68, mode: .remaining), "32 percent remaining")

        let reset = in_(2 * 3600 + 14 * 60 + 59.9)
        XCTAssertEqual(WatchText.countdown(to: reset, from: now), "2h 14m")
        XCTAssertEqual(UsageFormat.countdown(to: reset, from: now), "2h 14m")
        XCTAssertEqual(UsageFormat.longCountdown(to: reset, from: now), "2 hr 14 min")
        XCTAssertEqual(WatchText.spokenDuration(reset.timeIntervalSince(now)), "2 hours 14 minutes")
        XCTAssertEqual(UsageGraphText.spokenDuration(reset.timeIntervalSince(now)), "2 hours 14 minutes")
        XCTAssertEqual(WatchText.status(updatedAt: in_(-59.9), isSample: false, now: now), "Synced just now")
        XCTAssertEqual(WatchText.status(updatedAt: in_(-400 * 86_400), isSample: false, now: now), "Synced 400 d ago")

        // Years out is still counted in full, short of the ten-year limit.
        let years = in_(9 * 365 * 86_400)
        XCTAssertEqual(WatchText.countdown(to: years, from: now), "3285d 0h")
        XCTAssertEqual(UsageFormat.countdown(to: years, from: now), "3285d 0h")

        XCTAssertEqual(SafeNumber.int(42.9), 42)
        XCTAssertEqual(SafeNumber.int(-42.9), -42)
        XCTAssertEqual(SafeNumber.int(0), 0)
        XCTAssertEqual(SafeNumber.limited(86_400.5), 86_400.5)

        XCTAssertEqual(WidgetText.cacheAge(since: in_(-30), now: now), "Cached · just now")
        XCTAssertEqual(WidgetText.cacheAge(since: in_(-12 * 60 - 20), now: now), "Cached · 12 min ago")
        XCTAssertEqual(WidgetText.cacheAge(since: in_(-5 * 3600), now: now), "Cached · 5 hr ago")
        XCTAssertEqual(WidgetText.cacheAge(since: in_(-3 * 86_400), now: now), "Cached · 3 d ago")
        XCTAssertEqual(WidgetText.cacheAge(since: in_(60), now: now), "Cached · just now")

        func lead(_ seconds: TimeInterval) -> String? {
            projection(runsOutAt: now, resetsAt: in_(seconds)).leadBeforeResetText
        }
        XCTAssertEqual(lead(10), "1 min before it resets")
        XCTAssertEqual(lead(40 * 60), "40 min before it resets")
        XCTAssertEqual(lead(27 * 3600), "27 hr before it resets")
        XCTAssertEqual(lead(2 * 86_400), "2 days before it resets")

        func points(_ value: Double) -> String { UsageProjection.Budget(points: value, unit: .day).pointsText }
        XCTAssertEqual(points(10.4), "10")
        XCTAssertEqual(points(11.5), "12")
        XCTAssertEqual(points(360_000), "360000")
        XCTAssertEqual(points(4.84), "4.8")
        XCTAssertEqual(points(5), "5")
        XCTAssertEqual(points(0.52), "0.5")
        XCTAssertEqual(points(0.01), "<0.1")

        func basis(_ minutes: Double) -> String {
            UsageProjection(current: 40, now: now, resetsAt: in_(3600), ratePerHour: 5, projectedAtReset: 60,
                            runsOutAt: nil, basis: .recentTrend(minutes: minutes)).basisDescription
        }
        XCTAssertEqual(basis(15), "Projection from the last 15 min")
        XCTAssertEqual(basis(119.9), "Projection from the last 119 min")
        XCTAssertEqual(basis(120), "Projection from the last 2 hr")
        XCTAssertEqual(basis(504), "Projection from the last 8 hr")
    }
}
