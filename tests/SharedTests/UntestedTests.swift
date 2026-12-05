import XCTest

/// `untested` (optional Bool): present and true only for providers the companion has never
/// checked against a real account. Absent from older companions.
final class UntestedTests: XCTestCase {
    private func decodeProvider(_ fields: String) throws -> ProviderUsage {
        try decodeUsage(ProviderUsage.self, """
        {"id": "cursor", "name": "Cursor", \(fields) "account": null, "status": "ok", "error": null,
         "fetchedAt": null, "windows": []}
        """)
    }

    func testDecodesUntestedTrue() throws {
        let usage = try decodeProvider(#""untested": true,"#)
        XCTAssertEqual(usage.untested, true)
        XCTAssertTrue(usage.isUntested)
    }

    func testAbsentUntestedIsFalse() throws {
        let usage = try decodeProvider("")
        XCTAssertNil(usage.untested)
        XCTAssertFalse(usage.isUntested)
    }

    func testExplicitFalseIsNotUntested() throws {
        XCTAssertFalse(try decodeProvider(#""untested": false,"#).isUntested)
    }
}
