import XCTest

@MainActor
final class PairingCodeLifecycleTests: XCTestCase {
    func testRenewsTwiceThenStopsAfterThirdExpiry() async {
        let instant = ContinuousClock().now
        var fetches = 0
        var deadlines: [ContinuousClock.Instant] = []
        var events: [String] = []
        let lifecycle = PairingCodeLifecycle<Int>(
            fetch: { fetches += 1; return .success(fetches) },
            now: { instant },
            sleep: { deadlines.append($0) },
            publish: { event in
                switch event {
                case .received(let code): events.append("code \(code)")
                case .expired(let exhausted): events.append(exhausted ? "stop" : "renew")
                case .failed: XCTFail("Unexpected failure")
                }
            }
        )
        await lifecycle.run()
        XCTAssertEqual(fetches, 3)
        XCTAssertEqual(events, ["code 1", "renew", "code 2", "renew", "code 3", "stop"])
        XCTAssertEqual(deadlines, Array(repeating: instant.advanced(by: .seconds(300)), count: 3))
    }

    func testDeadlineStartsBeforeFetch() async {
        let start = ContinuousClock().now
        var current = start
        var deadline: ContinuousClock.Instant?
        let lifecycle = PairingCodeLifecycle<Int>(
            fetch: { current = start.advanced(by: .seconds(12)); return .success(1) },
            now: { current },
            sleep: { deadline = $0; throw CancellationError() },
            publish: { _ in }
        )
        await lifecycle.run()
        XCTAssertEqual(deadline, start.advanced(by: .seconds(300)))
    }

    func testManualRestartStartsFreshCount() async {
        let instant = ContinuousClock().now
        var fetches = 0
        var stops = 0
        let lifecycle = PairingCodeLifecycle<Int>(
            fetch: { fetches += 1; return .success(fetches) },
            now: { instant }, sleep: { _ in },
            publish: { if case .expired(exhausted: true) = $0 { stops += 1 } }
        )
        await lifecycle.run()
        await lifecycle.run()
        XCTAssertEqual(fetches, 6)
        XCTAssertEqual(stops, 2)
    }

    func testTransientFailuresBackOffAndStop() async {
        let instant = ContinuousClock().now
        var fetches = 0
        var deadlines: [ContinuousClock.Instant] = []
        var stops: [Bool] = []
        let lifecycle = PairingCodeLifecycle<Int>(
            fetch: { fetches += 1; return .failure(.unavailable) },
            now: { instant }, sleep: { deadlines.append($0) },
            publish: { if case .failed(.unavailable, let stopped) = $0 { stops.append(stopped) } }
        )
        await lifecycle.run()
        XCTAssertEqual(fetches, 3)
        XCTAssertEqual(stops, [false, false, true])
        XCTAssertEqual(deadlines, [instant.advanced(by: .seconds(5)), instant.advanced(by: .seconds(10))])
    }

    func testUpdateRequiredStopsWithoutRetry() async {
        var fetches = 0
        var stopped = false
        let lifecycle = PairingCodeLifecycle<Int>(
            fetch: { fetches += 1; return .failure(.updateRequired) },
            now: { ContinuousClock().now }, sleep: { _ in XCTFail("Should not retry") },
            publish: { if case .failed(.updateRequired, true) = $0 { stopped = true } }
        )
        await lifecycle.run()
        XCTAssertEqual(fetches, 1)
        XCTAssertTrue(stopped)
    }
    func testRenewalFailureIsReportedAfterExpiredCode() async {
        let instant = ContinuousClock().now
        var fetches = 0
        var events: [String] = []
        let lifecycle = PairingCodeLifecycle<Int>(
            fetch: {
                fetches += 1
                return fetches == 1 ? .success(1) : .failure(.updateRequired)
            },
            now: { instant }, sleep: { _ in },
            publish: { event in
                switch event {
                case .received: events.append("received")
                case .expired: events.append("expired")
                case .failed(.updateRequired, let stopped): events.append(stopped ? "failed and stopped" : "failed")
                case .failed: XCTFail("Wrong error")
                }
            }
        )
        await lifecycle.run()
        XCTAssertEqual(events, ["received", "expired", "failed and stopped"])
    }

    func testCancelledSleepStopsRenewal() async {
        var fetches = 0
        var expired = false
        let lifecycle = PairingCodeLifecycle<Int>(
            fetch: { fetches += 1; return .success(1) },
            now: { ContinuousClock().now }, sleep: { _ in throw CancellationError() },
            publish: { if case .expired = $0 { expired = true } }
        )
        await lifecycle.run()
        XCTAssertEqual(fetches, 1)
        XCTAssertFalse(expired)
    }

}
