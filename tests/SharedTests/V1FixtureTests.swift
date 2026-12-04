import XCTest

/// Decodes the golden `/v1/usage` file the companion writes
/// (`tests/fixtures/v1-usage.json`, from `companion/test_v1_fixture.py`) with the
/// Shared decoder, read by path relative to this file.
final class V1FixtureTests: XCTestCase {
    private func loadSnapshot() throws -> UsageSnapshot {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // SharedTests
            .deletingLastPathComponent()  // tests
            .appendingPathComponent("fixtures/v1-usage.json")
        return try JSONDecoder.usage.decode(UsageSnapshot.self, from: Data(contentsOf: url))
    }

    func testDecodesEnvelopeAndProviders() throws {
        let snapshot = try loadSnapshot()
        XCTAssertEqual(snapshot.companionVersion, "2.5.17")
        XCTAssertEqual(snapshot.host, "testbox")
        XCTAssertEqual(snapshot.generatedAt, date("2026-10-24T21:50:51Z"))
        XCTAssertEqual(snapshot.providers.map(\.id), ["claude", "openai", "openrouter", "cursor", "copilot", "zai"])
    }

    func testDecodesWindowsDetailsAndBreakdown() throws {
        let snapshot = try loadSnapshot()
        let claude = try XCTUnwrap(snapshot.provider(.claude))
        XCTAssertEqual(claude.windows.map(\.kind), ["session", "weekly", "model"])
        XCTAssertEqual(claude.planName, "Max")
        XCTAssertEqual(claude.windows[1].percent, 38.5)
        XCTAssertEqual(claude.windows[0].resetsAt, date("2026-10-25T01:40:00Z"))
        XCTAssertEqual(claude.details?.first?.label, "Extra usage")
        XCTAssertEqual(claude.breakdown?.rows.map(\.key), ["claude_code", "chat"])

        let credit = try XCTUnwrap(snapshot.provider(.openrouter)?.windows.first)
        XCTAssertEqual(credit.kind, "credit")
        XCTAssertNil(credit.resetsAt)
        XCTAssertNil(credit.windowSeconds)
        XCTAssertEqual(snapshot.provider(.cursor)?.windows.first?.kind, "monthly")
    }

    func testDecodesStatusesAndApiCostPeriods() throws {
        let snapshot = try loadSnapshot()
        XCTAssertEqual(snapshot.provider(.copilot)?.status, "not_signed_in")
        let failed = try XCTUnwrap(snapshot.provider(.zai))
        XCTAssertEqual(failed.status, "error")
        XCTAssertNotNil(failed.error)
        XCTAssertTrue(failed.windows.isEmpty)

        let cost = try XCTUnwrap(snapshot.provider(.claude)?.apiCost)
        XCTAssertEqual(Set(try XCTUnwrap(cost.periods).keys), ["day", "week", "month", "all"])
        XCTAssertFalse(try XCTUnwrap(cost.periods?["week"]?.models).isEmpty)
        XCTAssertNotNil(snapshot.provider(.openai)?.apiCost?.periods?["week"])
    }
}
