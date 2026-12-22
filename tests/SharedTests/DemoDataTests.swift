import XCTest

final class DemoDataTests: XCTestCase {
    private let now = referenceNow

    private func provider(_ id: String, in snapshot: UsageSnapshot) throws -> ProviderUsage {
        try XCTUnwrap(snapshot.providers.first { $0.id == id })
    }

    // MARK: - The sample snapshot

    func testProvidersAndNumbers() throws {
        let snapshot = DemoData.snapshot(now: now)
        XCTAssertEqual(snapshot.generatedAt, now)
        XCTAssertEqual(snapshot.host, DemoData.host)
        XCTAssertEqual(Set(snapshot.providers.map(\.id)), ["claude", "openai", "copilot", "openrouter"])

        let claude = try provider("claude", in: snapshot)
        XCTAssertEqual(claude.plan, "max")
        XCTAssertEqual(claude.window(.fiveHour)?.percent, 32)
        XCTAssertEqual(claude.window(.weekly)?.percent, 75)
        XCTAssertEqual(claude.window(.fable)?.percent, 4)
        XCTAssertNotNil(claude.breakdown)

        let codex = try provider("openai", in: snapshot)
        XCTAssertEqual(codex.plan, "pro")
        XCTAssertTrue(codex.isOK)
        XCTAssertNotNil(codex.window(.fiveHour))
        XCTAssertNotNil(codex.window(.weekly))

        let copilot = try provider("copilot", in: snapshot)
        XCTAssertEqual(copilot.plan, "pro+")
        XCTAssertNotNil(copilot.window(.monthly))

        let openRouter = try provider("openrouter", in: snapshot)
        XCTAssertEqual(openRouter.status, "not_signed_in")
        XCTAssertFalse(openRouter.isOK)
        XCTAssertTrue(openRouter.windows.isEmpty)
        XCTAssertFalse((openRouter.error ?? "").isEmpty)
    }

    func testCostAndTokenStats() throws {
        let snapshot = DemoData.snapshot(now: now)
        for id in ["claude", "openai"] {
            let cost = try XCTUnwrap(try provider(id, in: snapshot).apiCost)
            XCTAssertGreaterThan(cost.weekUSD, 0)
            XCTAssertGreaterThan(cost.monthUSD, cost.weekUSD)
            for range in APICostRange.allCases {
                let period = try XCTUnwrap(cost.period(range), "\(id) \(range)")
                XCTAssertGreaterThan(period.usd, 0)
                let split = (period.input ?? 0) + (period.output ?? 0) + (period.cacheRead ?? 0) + (period.cacheWrite ?? 0)
                XCTAssertEqual(period.tokens, split, "the token split adds up to the total")
                XCTAssertFalse((period.models ?? []).isEmpty)
            }
        }
    }

    func testEveryResetIsRelativeToNow() throws {
        let later = now.addingTimeInterval(9 * 86_400 + 1_234)
        for date in [now, later] {
            for provider in DemoData.snapshot(now: date).providers {
                for window in provider.windows {
                    let resetsAt = try XCTUnwrap(window.resetsAt)
                    let remaining = resetsAt.timeIntervalSince(date)
                    XCTAssertGreaterThan(remaining, 3_600, "\(provider.id) \(window.id) resets in the future")
                    XCTAssertLessThan(remaining, Double(try XCTUnwrap(window.windowSeconds)))
                    XCTAssertFalse(window.isReset(at: date))
                }
            }
        }
        // The same offsets, whenever the snapshot is made.
        let a = DemoData.snapshot(now: now), b = DemoData.snapshot(now: later)
        let shift = later.timeIntervalSince(now)
        for (x, y) in zip(a.providers.flatMap(\.windows), b.providers.flatMap(\.windows)) {
            XCTAssertEqual(x.percent, y.percent)
            XCTAssertEqual(try XCTUnwrap(y.resetsAt).timeIntervalSince(try XCTUnwrap(x.resetsAt)), shift, accuracy: 1e-6)
        }
    }

    func testSurvivesTheWireFormat() throws {
        let snapshot = DemoData.snapshot(now: date("2026-11-28T10:00:00Z"))
        let data = try JSONEncoder.usage.encode(snapshot)
        let decoded = try JSONDecoder.usage.decode(UsageSnapshot.self, from: data)
        XCTAssertEqual(decoded, snapshot)
        let history = DemoData.history(now: date("2026-11-28T10:00:00Z"))
        let back = try JSONDecoder.usage.decode(UsageHistory.self, from: try JSONEncoder.usage.encode(history))
        XCTAssertEqual(back.series.count, history.series.count)
    }

    // MARK: - History

    func testHistoryCoversEveryWindowOfEveryOKProvider() throws {
        let snapshot = DemoData.snapshot(now: now)
        let history = DemoData.history(now: now)
        for provider in snapshot.providers where provider.isOK {
            for window in provider.windows {
                let series = try XCTUnwrap(history.series(provider: provider.identityKey, window: window.id),
                                           "\(provider.id) \(window.id)")
                let samples = series.samples
                XCTAssertGreaterThan(samples.count, 20)
                XCTAssertEqual(series.resetsAt, window.resetsAt)
                // From the start of the window to now, rising to the window's percent.
                XCTAssertEqual(samples.first?.date, window.windowStart)
                XCTAssertEqual(try XCTUnwrap(samples.last).date.timeIntervalSince(now), 0, accuracy: 1e-6)
                XCTAssertEqual(try XCTUnwrap(samples.last).percent, window.percent, accuracy: 0.05)
                XCTAssertEqual(samples.first?.percent, 0)
                for (earlier, later) in zip(samples, samples.dropFirst()) {
                    XCTAssertLessThanOrEqual(earlier.percent, later.percent)
                    XCTAssertLessThan(earlier.date, later.date)
                }
            }
        }
        XCTAssertNil(history.series.first { $0.provider.hasPrefix("openrouter") })
    }

    // MARK: - Projections

    private func projections(at date: Date) -> [(provider: String, window: String, projection: UsageProjection?)] {
        let snapshot = DemoData.snapshot(now: date)
        let history = DemoData.history(now: date)
        return snapshot.providers.filter(\.isOK).flatMap { provider in
            provider.windows.map { window in
                let series = history.series(provider: provider.identityKey, window: window.id)
                let projection = UsageProjection.resolve(window: window, samples: series?.samples ?? [],
                                                         data: series?.prediction, now: date)
                return (provider.id, window.id, projection)
            }
        }
    }

    func testOnlyTheClaudeWeeklyWindowRunsOut() {
        // The same at any moment: the sample never drifts into a different story.
        let offsets: [TimeInterval] = [0, 1_800, 7_200, 3 * 86_400 + 77]
        for offset in offsets {
            let date = now.addingTimeInterval(offset)
            let running = projections(at: date).filter { $0.projection?.runsOutBeforeReset == true }
            XCTAssertEqual(running.map { "\($0.provider)/\($0.window)" }, ["claude/weekly"], "at +\(offset)s")
        }
    }

    func testNextLimitBannerShowsTheClaudeWeekly() throws {
        let items = projections(at: now).map { (id: "\($0.provider)/\($0.window)", projection: $0.projection) }
        let best = try XCTUnwrap(UsageProjection.earliestRunOut(items))
        XCTAssertEqual(best.id, "claude/weekly")
        let lines = try XCTUnwrap(best.projection.bannerLines(title: "Weekly limit", windowSeconds: 604_800))
        XCTAssertTrue(lines.headline.hasPrefix("Weekly limit runs out"), lines.headline)
        XCTAssertTrue(lines.detail.contains("before it resets"), lines.detail)
        // It runs out well before the reset, so there is something to slow down for.
        XCTAssertNotNil(best.projection.budget(windowSeconds: 604_800))
    }

    func testEveryOKWindowHasAProjectionForTheCharts() {
        for item in projections(at: now) {
            XCTAssertNotNil(item.projection, "\(item.provider)/\(item.window)")
        }
    }

    // MARK: - Demo mode rules

    private func client(answered: Bool = true) -> PairedClient {
        PairedClient(name: "Mac", config: CompanionConfig(localURL: "http://192.168.1.20:47300", remoteURL: nil, token: "fake-token"),
                     snapshot: answered ? DemoData.snapshot(now: now) : nil)
    }

    func testDemoIsOfferedOnlyWithoutRealClients() {
        XCTAssertTrue(DemoMode.isAvailable(clients: []))
        XCTAssertFalse(DemoMode.isAvailable(clients: [client()]))
        // A pairing that never answered has nothing real to hide; one that did always wins.
        XCTAssertTrue(DemoMode.isAvailable(clients: [client(answered: false)]))
        XCTAssertFalse(DemoMode.isAvailable(clients: [client(answered: false), client()]))
    }

    func testDemoIsActiveOnlyWhenFlaggedAndUnpaired() {
        XCTAssertTrue(DemoMode.isActive(flag: true, clients: []))
        XCTAssertFalse(DemoMode.isActive(flag: false, clients: []))
        // A flag left over next to a real client never shows sample data.
        XCTAssertFalse(DemoMode.isActive(flag: true, clients: [client()]))
        XCTAssertTrue(DemoMode.isActive(flag: true, clients: [client(answered: false)]))
        XCTAssertFalse(DemoMode.isActive(flag: false, clients: [client(answered: false)]))
    }

    func testSampleProviderKeys() {
        let snapshot = DemoData.snapshot(now: now)
        for provider in snapshot.providers where provider.account != nil {
            XCTAssertTrue(DemoData.isSampleProviderKey(provider.identityKey), provider.identityKey)
        }
        XCTAssertFalse(DemoData.isSampleProviderKey("claude|someone@real.example"))
        XCTAssertFalse(DemoData.isSampleProviderKey("claude|unknown"))
        XCTAssertFalse(DemoData.isSampleProviderKey(""))
    }
}
