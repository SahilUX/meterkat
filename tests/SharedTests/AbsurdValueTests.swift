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
    }
}
