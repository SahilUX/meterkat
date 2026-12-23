import XCTest

final class HandoffTests: XCTestCase {
    private func provider(_ id: String, account: String?, windows: [String] = ["five_hour", "weekly"]) throws -> ProviderUsage {
        let list = windows.map { #"{"id":"\#($0)","kind":"weekly","label":"Limit","percent":10}"# }.joined(separator: ",")
        let account = account.map { "\"\($0)\"" } ?? "null"
        return try decodeUsage(ProviderUsage.self,
                               #"{"id":"\#(id)","name":"P","account":\#(account),"status":"ok","windows":[\#(list)]}"#)
    }

    /// Through an activity, as the other device receives it.
    private func received(_ target: HandoffTarget) throws -> HandoffTarget {
        let activity = NSUserActivity(activityType: HandoffTarget.activityType)
        target.fill(activity)
        return try XCTUnwrap(HandoffTarget(activity))
    }

    func testOpensTheSameAccountAndLimit() throws {
        let providers = try [provider("claude", account: "a@example.test"), provider("claude", account: "b@example.test")]
        let target = try received(HandoffTarget(providerKey: "claude|b@example.test", windowID: "weekly"))
        let found = try XCTUnwrap(target.match(in: providers))
        XCTAssertEqual(found.providerKey, "claude|b@example.test")
        XCTAssertEqual(found.windowID, "weekly")
    }

    func testAnythingMissingFallsBackWithoutAnError() throws {
        let claude = try provider("claude", account: "a@example.test", windows: ["weekly"])
        let gone = HandoffTarget(providerKey: "claude|a@example.test", windowID: "five_hour")
        XCTAssertEqual(gone.match(in: [claude])?.providerKey, "claude|a@example.test")
        XCTAssertNil(gone.match(in: [claude])?.windowID)
        XCTAssertNil(HandoffTarget(providerKey: "claude|b@example.test").match(in: [claude]))
        XCTAssertNil(HandoffTarget(providerKey: "openai|a@example.test").match(in: [claude]))
        XCTAssertNil(try received(HandoffTarget()).match(in: [claude]))
        XCTAssertNil(HandoffTarget(NSUserActivity(activityType: "com.example.other")))
    }

    func testAnUnknownAccountMatchesTheOnlyOne() throws {
        let known = try provider("claude", account: "a@example.test")
        let unknown = try provider("claude", account: nil)
        XCTAssertNotNil(HandoffTarget(providerKey: "claude|unknown").match(in: [known]))
        XCTAssertNotNil(HandoffTarget(providerKey: "claude|a@example.test").match(in: [unknown]))
        XCTAssertNil(HandoffTarget(providerKey: "claude|unknown").match(in: [known, try provider("claude", account: "b@example.test")]))
    }

    func testAWaitingHandoffLapses() {
        let received = Date(timeIntervalSince1970: 1_000_000)
        let pending = PendingHandoff(target: HandoffTarget(providerKey: "claude|unknown"), received: received)
        XCTAssertTrue(pending.isCurrent(at: received))
        XCTAssertTrue(pending.isCurrent(at: received.addingTimeInterval(29)))
        XCTAssertFalse(pending.isCurrent(at: received.addingTimeInterval(31)))
        XCTAssertFalse(pending.isCurrent(at: received.addingTimeInterval(-3600)))
    }

    func testSendsOnlyIdentifiers() {
        let info = HandoffTarget(providerKey: "claude|a@example.test", windowID: "weekly").userInfo
        XCTAssertEqual(Set(info.keys), ["provider", "account", "window"])
        XCTAssertFalse(info.values.contains { $0.contains("@") || $0.contains("example") })
        XCTAssertEqual(HandoffTarget().userInfo, [:])
    }
}
