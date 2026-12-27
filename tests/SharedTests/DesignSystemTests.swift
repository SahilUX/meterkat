import CoreText
import SwiftUI
import XCTest

/// The 2026 design system's pure parts: the graph's words, the one-time
/// bars-to-graphs migration and the type table.
final class DesignSystemTests: XCTestCase {
    private func plainSpaces(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    // MARK: - Spoken summary

    func testInspectionTimeShareUsesTheReportedCycleAfterRefill() {
        XCTAssertEqual(UsageGraphText.timeShare(elapsed: 604_800 * 0.38, length: 604_800, mode: .used), "38% of week passed")
        XCTAssertEqual(UsageGraphText.timeShare(elapsed: 604_800 * 0.38, length: 604_800, mode: .remaining), "62% of week left")
        XCTAssertEqual(UsageGraphText.timeShare(elapsed: 18_000, length: 18_000, mode: .remaining), "0% of 5 hours left")
        XCTAssertNil(UsageGraphText.timeShare(elapsed: 1, length: 0, mode: .used))
    }

    func testSpokenSummaryMatchesTheSpecExample() {
        let summary = UsageGraphText.spokenSummary(
            provider: "Claude", window: "Weekly limit", usedPercent: 68, mode: .used,
            resetsAt: referenceNow.addingTimeInterval(3 * 86_400 + 5 * 3_600),
            updatedAt: referenceNow.addingTimeInterval(-10 * 60), now: referenceNow)
        XCTAssertEqual(summary, "Claude, weekly limit, 68 percent used, resets in 3 days, updated 10 minutes ago")
    }

    func testSpokenSummaryInRemainingModeSaysRemaining() {
        let summary = UsageGraphText.spokenSummary(
            provider: "Claude", window: "Current session", usedPercent: 68, mode: .remaining,
            resetsAt: referenceNow.addingTimeInterval(2 * 3_600 + 14 * 60), updatedAt: nil, now: referenceNow)
        XCTAssertEqual(summary, "Claude, current session, 32 percent remaining, resets in 2 hours 14 minutes")
    }

    func testSpokenSummaryKeepsModelNamesAndSaysCached() {
        let summary = UsageGraphText.spokenSummary(
            provider: "Claude", window: "Fable weekly", usedPercent: 41.6, mode: .used,
            resetsAt: nil, updatedAt: referenceNow.addingTimeInterval(-30), isCached: true, now: referenceNow)
        XCTAssertEqual(summary, "Claude, Fable weekly, 42 percent used, cached just now")
    }

    func testSpokenSummaryOverTheLimitAndAfterReset() {
        let over = UsageGraphText.spokenSummary(
            provider: nil, window: "Monthly limit", usedPercent: 112, mode: .used,
            resetsAt: referenceNow.addingTimeInterval(-60), updatedAt: nil, now: referenceNow)
        XCTAssertEqual(over, "monthly limit, 112 percent used, has reset")
        XCTAssertEqual(UsageGraphText.spokenValue(usedPercent: 112, mode: .remaining), "0 percent remaining")
    }

    func testSpokenDurations() {
        XCTAssertEqual(UsageGraphText.spokenDuration(30), "1 minute")
        XCTAssertEqual(UsageGraphText.spokenDuration(12 * 60), "12 minutes")
        XCTAssertEqual(UsageGraphText.spokenDuration(3_600), "1 hour")
        XCTAssertEqual(UsageGraphText.spokenDuration(2 * 3_600 + 60), "2 hours 1 minute")
        XCTAssertEqual(UsageGraphText.spokenDuration(86_400), "1 day")
        XCTAssertEqual(UsageGraphText.spokenDuration(86_400 + 4 * 3_600), "1 day 4 hours")
        XCTAssertEqual(UsageGraphText.spokenDuration(3 * 86_400 + 21 * 3_600), "3 days")
    }

    // MARK: - Reset line and axis

    func testResetLine() throws {
        XCTAssertEqual(Locale.current.identifier, "en_US", "Run with the SharedTests scheme")
        let later = UsageGraphText.resetLine(resetsAt: referenceNow.addingTimeInterval(3 * 86_400 + 21 * 3_600), now: referenceNow)
        XCTAssertEqual(later.map(plainSpaces), "Resets Wed 6:50 PM · in 3d 21h")
        let today = UsageGraphText.resetLine(resetsAt: referenceNow.addingTimeInterval(70 * 60), now: referenceNow)
        XCTAssertEqual(today.map(plainSpaces), "Resets 11:00 PM · in 1h 10m")
        XCTAssertNil(UsageGraphText.resetLine(resetsAt: referenceNow, now: referenceNow))
        XCTAssertNil(UsageGraphText.resetLine(resetsAt: nil, now: referenceNow))
    }

    func testAxisLabelsUseTimeForShortWindowsAndDateForLongOnes() {
        XCTAssertEqual(plainSpaces(UsageGraphText.axisLabel(referenceNow, windowSeconds: 18_000)), "9:50 PM")
        XCTAssertEqual(UsageGraphText.axisLabel(referenceNow, windowSeconds: 7 * 86_400), "Oct 24")
    }

    func testAnAxisEndTooCloseToNowIsDropped() {
        func ends(_ fraction: Double, onlyNow: Bool = false) -> [Bool] {
            let edges = UsageGraphText.axisEdges(nowFraction: fraction, onlyNow: onlyNow)
            return [edges.start, edges.end]
        }
        XCTAssertEqual(ends(0), [false, true])
        XCTAssertEqual(ends(0.28), [false, true])
        XCTAssertEqual(ends(0.29), [true, true])
        XCTAssertEqual(ends(0.71), [true, true])
        XCTAssertEqual(ends(0.72), [true, false])
        XCTAssertEqual(ends(1), [true, false])
        for fraction in [0, 0.5, 1] { XCTAssertEqual(ends(fraction, onlyNow: true), [false, false]) }
    }

    func testNowEndsAtItsPointOnlyNearTheReset() {
        for fraction in [0, 0.06, 0.5, 0.94] { XCTAssertFalse(UsageGraphText.nowLabelEndsAtPoint(nowFraction: fraction)) }
        for fraction in [0.95, 1] { XCTAssertTrue(UsageGraphText.nowLabelEndsAtPoint(nowFraction: fraction)) }
    }

    // MARK: - Migration

    func testMigrationTurnsBarsIntoGraphsAndKeepsEverythingElse() throws {
        var settings = UsageSettings()
        settings.usageStyle = .bars
        settings.barMode = .remaining
        settings[.claude].limitThreshold = 90
        settings[.openai].enabled = false
        let migrated = try XCTUnwrap(DesignMigration.migrate(settings, recordedVersion: 0))
        XCTAssertEqual(migrated.usageStyle, .graph)
        XCTAssertEqual(migrated.barMode, .remaining)
        XCTAssertEqual(migrated.providers, settings.providers)
    }

    func testMigrationKeepsGraphs() throws {
        var settings = UsageSettings()
        settings.usageStyle = .graph
        settings.barMode = .used
        let migrated = try XCTUnwrap(DesignMigration.migrate(settings, recordedVersion: 0))
        XCTAssertEqual(migrated, settings)
    }

    func testMigrationRunsOnlyOnce() {
        var settings = UsageSettings()
        settings.usageStyle = .bars
        XCTAssertNil(DesignMigration.migrate(settings, recordedVersion: DesignMigration.version))
    }

    func testMacPanelStyleMigration() throws {
        let suite = "DesignSystemTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("bars", forKey: "panelStyle")
        defaults.set("remaining", forKey: "barMode")
        defaults.set("claude", forKey: "selectedProvider")

        DesignMigration.migratePanelStyle(defaults: defaults, styleKey: "panelStyle")
        XCTAssertEqual(defaults.string(forKey: "panelStyle"), "graph")
        XCTAssertEqual(defaults.integer(forKey: DesignMigration.key), 1)
        XCTAssertEqual(defaults.string(forKey: "barMode"), "remaining")
        XCTAssertEqual(defaults.string(forKey: "selectedProvider"), "claude")

        // Already migrated: a later value is left alone.
        defaults.set("bars", forKey: "panelStyle")
        DesignMigration.migratePanelStyle(defaults: defaults, styleKey: "panelStyle")
        XCTAssertEqual(defaults.string(forKey: "panelStyle"), "bars")
    }

    func testOldSettingsWithoutAStyleDecodeAsGraphs() throws {
        let json = Data(#"{"barMode":"remaining","providers":{}}"#.utf8)
        let settings = try JSONDecoder().decode(UsageSettings.self, from: json)
        XCTAssertEqual(settings.usageStyle, .graph)
        XCTAssertEqual(settings.barMode, .remaining)
    }

    // MARK: - Type

    func testBundledFontsRegisterUnderTheirPostScriptNames() {
        XCTAssertEqual(Brand.registeredFaces, Brand.Face.allCases)
    }

    func testTypeTableSizes() {
        XCTAssertEqual(BrandRole.number.size(in: .phone), 40)
        XCTAssertEqual(BrandRole.number.size(in: .phone, prominent: true), 96)
        XCTAssertEqual(BrandRole.number.size(in: .macPopover), 30)
        XCTAssertEqual(BrandRole.number.size(in: .widget, prominent: true), 44)
        XCTAssertEqual(BrandRole.title.size(in: .phone), 44)
        XCTAssertEqual(BrandRole.title.size(in: .phoneSheet), 28)
        XCTAssertEqual(BrandRole.body.size(in: .phone), 16)
        XCTAssertEqual(BrandRole.section.size(in: .phone), 15)
        XCTAssertEqual(BrandRole.title.size(in: .macWindow), 32)
        XCTAssertEqual(BrandRole.section.size(in: .watch), 17)
        XCTAssertEqual(BrandRole.body.size(in: .macPopover), 13)
        XCTAssertEqual(BrandRole.label.size(in: .phone), 17)
        XCTAssertEqual(BrandRole.meta.size(in: .widget), 12)
    }

    func testTitleFallsBackToSemiBoldAtAccessibilitySizes() {
        XCTAssertEqual(BrandRole.title.face(accessibilitySize: false), .display)
        XCTAssertEqual(BrandRole.title.face(accessibilitySize: true), .semiBold)
        XCTAssertEqual(BrandRole.number.face(accessibilitySize: true), .display)
    }
}
