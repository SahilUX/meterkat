import Foundation
import XCTest

/// The Mac update flow's pure parts (Shared/UpdateFlow.swift): the state
/// machine Sparkle's callbacks drive, the background-helper decision, the
/// "What's new" paragraph and the build-number rule.
final class UpdateFlowTests: XCTestCase {
    private func flow(_ events: [UpdateFlow.Event], from start: UpdateFlow = UpdateFlow()) -> UpdateFlow {
        var flow = start
        events.forEach { flow.handle($0) }
        return flow
    }

    // MARK: - Transitions

    func testBackgroundCheckThatFindsAnUpdateGoesStraightToAvailable() {
        let result = flow([.appUpdateFound(whatsNew: "Graphs everywhere.")])
        XCTAssertEqual(result.phase, .available(.init(whatsNew: "Graphs everywhere.", includesApp: true)))
        XCTAssertEqual(result.appStep, .waiting)
        XCTAssertEqual(result.helperStep, .waiting)
    }

    func testCheckNowWithNothingNewSaysUpToDateAndCanBeClosed() {
        var result = flow([.checkStarted])
        XCTAssertEqual(result.phase, .checking)
        result.handle(.noAppUpdate)
        result.handle(.sparkleDismissed)
        XCTAssertEqual(result.phase, .upToDate, "Sparkle ending its session keeps the result on screen")
        result.handle(.acknowledged)
        XCTAssertEqual(result.phase, .idle)
    }

    func testDownloadProgressFollowsTheBytes() {
        var result = flow([.appUpdateFound(whatsNew: nil), .downloadStarted])
        XCTAssertEqual(result.phase, .downloading(progress: nil), "No size yet: indeterminate")
        result.handle(.expectedLength(1_000))
        result.handle(.receivedData(250))
        XCTAssertEqual(result.phase, .downloading(progress: 0.25))
        XCTAssertEqual(result.appStep, .inProgress(0.25))
        XCTAssertEqual(result.stepDetail(isApp: true), "Downloading… 25%")
        result.handle(.receivedData(5_000))
        XCTAssertEqual(result.phase, .downloading(progress: 1), "A wrong expected size never passes 100%")
    }

    func testFullAppUpdateRunsThroughEveryStep() {
        let result = flow([.appUpdateFound(whatsNew: nil), .downloadStarted, .expectedLength(10), .receivedData(10),
                           .extractionStarted, .extractionProgress(0.5), .readyToInstall, .installing])
        XCTAssertEqual(result.phase, .installing)
        XCTAssertEqual(result.appStep, .inProgress(nil))
        XCTAssertEqual(result.stepDetail(isApp: true), "Installing and restarting…")
        XCTAssertTrue(result.isWorking)
    }

    func testDownloadFailureSaysSoAndChangesNothing() {
        let result = flow([.appUpdateFound(whatsNew: nil), .downloadStarted, .receivedData(10), .sparkleFailed,
                           .sparkleDismissed])
        XCTAssertEqual(result.phase, .failed(stage: .download, message: UpdateFlow.downloadFailedMessage))
        XCTAssertEqual(UpdateFlow.downloadFailedMessage,
                       "Couldn't download the update. Check your connection and try again.")
        XCTAssertEqual(result.appStep, .failed)
        XCTAssertEqual(result.helperStep, .waiting)
        XCTAssertFalse(result.appUpdated)
    }

    func testFailureWhileInstallingIsAnInstallFailure() {
        let result = flow([.appUpdateFound(whatsNew: nil), .downloadStarted, .extractionStarted, .sparkleFailed])
        XCTAssertEqual(result.phase, .failed(stage: .install, message: UpdateFlow.installFailedMessage))
    }

    func testFailedCheckIsACheckFailure() {
        let result = flow([.checkStarted, .sparkleFailed])
        XCTAssertEqual(result.phase, .failed(stage: .check, message: UpdateFlow.checkFailedMessage))
    }

    func testHelperStepAfterRelaunchSucceeds() {
        var result = UpdateFlow()
        result.markAppUpdated()
        result.handle(.helperStarted)
        XCTAssertEqual(result.phase, .companionUpdating)
        XCTAssertEqual(result.appStep, .done)
        XCTAssertEqual(result.helperStep, .inProgress(nil))
        result.handle(.helperFinished)
        XCTAssertEqual(result.phase, .allDone)
        XCTAssertEqual(result.appStep, .done)
        XCTAssertEqual(result.helperStep, .done)
        result.handle(.acknowledged)
        XCTAssertEqual(result.phase, .idle)
        XCTAssertFalse(result.appUpdated)
    }

    func testHelperFailureAfterTheAppKeepsTheAppAndOffersOnlyTheHelperAgain() {
        var result = UpdateFlow()
        result.markAppUpdated()
        result.handle(.helperStarted)
        result.handle(.helperFailed)
        XCTAssertEqual(result.phase, .failed(stage: .companion,
                                             message: "Meterkat is updated, but its background helper isn't yet."))
        XCTAssertEqual(result.appStep, .done)
        XCTAssertEqual(result.helperStep, .failed)
        // Try again reruns only the helper step.
        result.handle(.helperStarted)
        XCTAssertEqual(result.appStep, .done)
        XCTAssertEqual(result.helperStep, .inProgress(nil))
    }

    func testHelperOnlyUpdateWhenTheAppIsCurrent() {
        var result = flow([.helperOutdated])
        XCTAssertEqual(result.phase, .available(.init(whatsNew: nil, includesApp: false)))
        XCTAssertEqual(result.appStep, .done)
        XCTAssertEqual(result.stepDetail(isApp: true), "Up to date")
        result.handle(.helperStarted)
        result.handle(.helperFailed)
        XCTAssertEqual(result.phase, .failed(stage: .companion, message: UpdateFlow.helperFailedMessage),
                       "Without an app update the message doesn't claim one")
    }

    func testHelperOfferNeverReplacesAnAppUpdateOrWorkInProgress() {
        let app = flow([.appUpdateFound(whatsNew: "x"), .helperOutdated])
        XCTAssertEqual(app.phase, .available(.init(whatsNew: "x", includesApp: true)))
        let downloading = flow([.downloadStarted, .helperOutdated])
        XCTAssertEqual(downloading.phase, .downloading(progress: nil))
    }

    func testHelperOfferWithdrawsWhenTheHelperCatchesUp() {
        XCTAssertEqual(flow([.helperOutdated, .helperCurrent]).phase, .idle)
        XCTAssertEqual(flow([.appUpdateFound(whatsNew: nil), .helperCurrent]).phase,
                       .available(.init(whatsNew: nil, includesApp: true)))
    }

    func testSparkleDismissingAnAbandonedStepGoesIdleButKeepsOffersAndResults() {
        XCTAssertEqual(flow([.checkStarted, .sparkleDismissed]).phase, .idle)
        XCTAssertEqual(flow([.downloadStarted, .sparkleDismissed]).phase, .idle)
        XCTAssertEqual(flow([.appUpdateFound(whatsNew: nil), .sparkleDismissed]).phase,
                       .available(.init(whatsNew: nil, includesApp: true)), "Later keeps Settings offering it")
        XCTAssertEqual(flow([.helperStarted, .sparkleDismissed]).phase, .companionUpdating)
    }

    func testAFoundUpdateNeverInterruptsADownload() {
        let result = flow([.appUpdateFound(whatsNew: nil), .downloadStarted, .appUpdateFound(whatsNew: "late")])
        XCTAssertEqual(result.phase, .downloading(progress: nil))
    }

    func testReleaseNotesArrivingLaterFillInWhatsNew() {
        let result = flow([.appUpdateFound(whatsNew: nil), .appUpdateFound(whatsNew: "Later notes.")])
        XCTAssertEqual(result.phase, .available(.init(whatsNew: "Later notes.", includesApp: true)))
    }

    func testClosingAFailureChangesNothingAndGoesIdle() {
        XCTAssertEqual(flow([.downloadStarted, .sparkleFailed, .acknowledged]).phase, .idle)
    }

    func testUserFacingMessagesHaveNoVersionJargon() {
        let messages = [UpdateFlow.downloadFailedMessage, UpdateFlow.checkFailedMessage,
                        UpdateFlow.installFailedMessage, UpdateFlow.helperFailedAfterAppMessage,
                        UpdateFlow.helperFailedMessage]
        for message in messages {
            XCTAssertNil(message.range(of: "\\d+\\.\\d+", options: .regularExpression), message)
            XCTAssertFalse(message.lowercased().contains("companion"), message)
        }
    }

    // MARK: - Background helper decision

    func testHelperRunsAfterAnAppUpdateWhenOlderOrNotAnswering() {
        XCTAssertEqual(UpdateFlow.helperAction(appJustUpdated: true, helperInstalled: true,
                                               runningVersion: "2.5.22", bundledVersion: "2.6.0"), .run)
        XCTAssertEqual(UpdateFlow.helperAction(appJustUpdated: true, helperInstalled: true,
                                               runningVersion: nil, bundledVersion: "2.6.0"), .run)
    }

    func testHelperIsOfferedWhenOnlyItIsOutdated() {
        XCTAssertEqual(UpdateFlow.helperAction(appJustUpdated: false, helperInstalled: true,
                                               runningVersion: "2.5.9", bundledVersion: "2.5.10"), .offer)
        XCTAssertEqual(UpdateFlow.helperAction(appJustUpdated: false, helperInstalled: true,
                                               runningVersion: nil, bundledVersion: "2.6.0"), .skip,
                       "Not answering without an app update is the status banner's job")
    }

    func testHelperIsLeftAloneWhenCurrentNewerOrNotInstalled() {
        XCTAssertEqual(UpdateFlow.helperAction(appJustUpdated: true, helperInstalled: true,
                                               runningVersion: "2.6.0", bundledVersion: "2.6.0"), .skip)
        XCTAssertEqual(UpdateFlow.helperAction(appJustUpdated: false, helperInstalled: true,
                                               runningVersion: "2.7.0", bundledVersion: "2.6.0"), .skip)
        XCTAssertEqual(UpdateFlow.helperAction(appJustUpdated: true, helperInstalled: false,
                                               runningVersion: "2.5.0", bundledVersion: "2.6.0"), .skip)
        XCTAssertEqual(UpdateFlow.helperAction(appJustUpdated: true, helperInstalled: true,
                                               runningVersion: "2.5.0", bundledVersion: nil), .skip)
    }

    func testRelaunchFlagMatchesTheInstalledBuild() {
        XCTAssertTrue(UpdateFlow.didInstall(target: "20700", runningBuild: "20700"))
        XCTAssertTrue(UpdateFlow.didInstall(target: "20700", runningBuild: "20701"))
        XCTAssertFalse(UpdateFlow.didInstall(target: "20700", runningBuild: "20603"))
        XCTAssertFalse(UpdateFlow.didInstall(target: "100000", runningBuild: "20603"), "Numeric, not text")
    }

    // MARK: - Pending helper step across launches

    func testLaunchAfterTheInstallMakesTheHelperStepPending() {
        let fresh = UpdateFlow.launchState(installingBuild: "20700", helperPending: false, runningBuild: "20700")
        XCTAssertTrue(fresh.appJustInstalled)
        XCTAssertTrue(fresh.helperPending, "Recorded before the build key is spent")
        let notInstalled = UpdateFlow.launchState(installingBuild: "20700", helperPending: false, runningBuild: "20603")
        XCTAssertFalse(notInstalled.appJustInstalled)
        XCTAssertFalse(notInstalled.helperPending)
        let interrupted = UpdateFlow.launchState(installingBuild: nil, helperPending: true, runningBuild: "20700")
        XCTAssertFalse(interrupted.appJustInstalled)
        XCTAssertTrue(interrupted.helperPending, "A step owed from an earlier launch stays owed")
        let failedInstallWhileOwed = UpdateFlow.launchState(installingBuild: "20800", helperPending: true,
                                                            runningBuild: "20700")
        XCTAssertTrue(failedInstallWhileOwed.helperPending, "A later failed install doesn't drop the owed step")
        XCTAssertEqual(UpdateFlow.launchState(installingBuild: nil, helperPending: false, runningBuild: "20700").helperPending,
                       false)
    }

    func testResumeRunsTheStepOnTheFirstLaunchOfTheUpdate() {
        XCTAssertEqual(UpdateFlow.resumeAction(appJustInstalled: true, helperPending: true, helperInstalled: true,
                                               runningVersion: "2.5.22", bundledVersion: "2.6.0"), .run)
        XCTAssertEqual(UpdateFlow.resumeAction(appJustInstalled: true, helperPending: true, helperInstalled: true,
                                               runningVersion: nil, bundledVersion: "2.6.0"), .run,
                       "Not answering: reinstalling restarts it")
    }

    func testResumeAfterAnInterruptedStepOffersTryAgainEvenOffline() {
        XCTAssertEqual(UpdateFlow.resumeAction(appJustInstalled: false, helperPending: true, helperInstalled: true,
                                               runningVersion: "2.5.22", bundledVersion: "2.6.0"), .retry)
        XCTAssertEqual(UpdateFlow.resumeAction(appJustInstalled: false, helperPending: true, helperInstalled: true,
                                               runningVersion: nil, bundledVersion: "2.6.0"), .retry,
                       "Offline at launch keeps the step instead of dropping it")
        // The restored state: the app is done, only the helper is offered again.
        var restored = UpdateFlow()
        restored.markAppUpdated()
        restored.handle(.helperFailed)
        XCTAssertEqual(restored.phase, .failed(stage: .companion, message: UpdateFlow.helperFailedAfterAppMessage))
        XCTAssertEqual(UpdateFlow.helperFailedAfterAppMessage, "Meterkat is updated, but its background helper isn't yet.")
        XCTAssertEqual(restored.appStep, .done)
        XCTAssertEqual(restored.helperStep, .failed)
    }

    func testResumeFinishesWhenNoStepIsNeeded() {
        XCTAssertEqual(UpdateFlow.resumeAction(appJustInstalled: false, helperPending: false, helperInstalled: true,
                                               runningVersion: "2.5.0", bundledVersion: "2.6.0"), .nothing)
        XCTAssertEqual(UpdateFlow.resumeAction(appJustInstalled: true, helperPending: true, helperInstalled: true,
                                               runningVersion: "2.6.0", bundledVersion: "2.6.0"),
                       .finished(.alreadyCurrent))
        XCTAssertEqual(UpdateFlow.resumeAction(appJustInstalled: false, helperPending: true, helperInstalled: true,
                                               runningVersion: "2.6.0", bundledVersion: "2.6.0"),
                       .finished(.alreadyCurrent), "The interrupted attempt got far enough")
        XCTAssertEqual(UpdateFlow.resumeAction(appJustInstalled: true, helperPending: true, helperInstalled: false,
                                               runningVersion: nil, bundledVersion: "2.6.0"),
                       .finished(.notApplicable))
    }

    // MARK: - Helper verification

    func testHelperCountsAsUpdatedOnlyWhenItReportsTheBundledVersion() {
        XCTAssertTrue(UpdateFlow.helperIsCurrent(runningVersion: "2.6.0", bundledVersion: "2.6.0"))
        XCTAssertTrue(UpdateFlow.helperIsCurrent(runningVersion: "2.6.1", bundledVersion: "2.6.0"))
        XCTAssertFalse(UpdateFlow.helperIsCurrent(runningVersion: "2.5.22", bundledVersion: "2.6.0"),
                       "Still the old process")
        XCTAssertFalse(UpdateFlow.helperIsCurrent(runningVersion: nil, bundledVersion: "2.6.0"), "Not answering yet")
    }

    func testUnverifiedHelperAfterTheAppIsARetryableHelperFailure() {
        var result = UpdateFlow()
        result.markAppUpdated()
        result.handle(.helperStarted)
        result.handle(.helperFailed)
        XCTAssertEqual(result.phase, .failed(stage: .companion, message: UpdateFlow.helperFailedAfterAppMessage))
        XCTAssertNotEqual(result.phase, .allDone)
        XCTAssertFalse(UpdateFlow.helperNotAnsweringDetail.lowercased().contains("companion"))
        XCTAssertFalse(UpdateFlow.helperInterruptedDetail.lowercased().contains("companion"))
    }

    // MARK: - Sparkle offers

    func testOffersAreRefusedWhileWorkIsUnderWay() {
        XCTAssertFalse(flow([.helperStarted]).acceptsOffer, "Helper step running: Sparkle's offer is dismissed")
        XCTAssertFalse(flow([.appUpdateFound(whatsNew: nil), .downloadStarted]).acceptsOffer)
        XCTAssertFalse(flow([.downloadStarted, .readyToInstall]).acceptsOffer)
        XCTAssertTrue(flow([.checkStarted]).acceptsOffer, "A check the person started takes its result")
        XCTAssertTrue(UpdateFlow().acceptsOffer)
        XCTAssertTrue(flow([.helperStarted, .helperFailed]).acceptsOffer)
        // Refused offers leave the helper step alone.
        XCTAssertEqual(flow([.helperStarted, .appUpdateFound(whatsNew: "x")]).phase, .companionUpdating)
    }

    func testOpeningAnInformationOnlyReleaseClosesTheOffer() {
        XCTAssertEqual(flow([.appUpdateFound(whatsNew: "x"), .offerClosed]).phase, .idle)
        XCTAssertEqual(flow([.downloadStarted, .offerClosed]).phase, .downloading(progress: nil),
                       "Only an offer is closed")
    }

    // MARK: - Skipped helper step

    func testNoHelperOnThisMacShowsTheRowAsNotApplicable() {
        var result = UpdateFlow()
        result.markAppUpdated()
        result.handle(.helperNotNeeded(.notApplicable))
        XCTAssertEqual(result.phase, .allDone)
        XCTAssertEqual(result.appStep, .done)
        XCTAssertEqual(result.helperStep, .notApplicable)
        XCTAssertEqual(result.stepDetail(isApp: false), "Not set up on this Mac")
        XCTAssertNotEqual(result.stepDetail(isApp: false), "Updated")
        result.handle(.acknowledged)
        XCTAssertNil(result.helperResult)
    }

    func testCurrentHelperIsUpToDateNotUpdated() {
        var result = UpdateFlow()
        result.markAppUpdated()
        result.handle(.helperNotNeeded(.alreadyCurrent))
        XCTAssertEqual(result.helperStep, .done)
        XCTAssertEqual(result.stepDetail(isApp: false), "Up to date")
        XCTAssertEqual(result.stepDetail(isApp: true), "Updated")
        let ran = flow([.helperStarted, .helperFinished])
        XCTAssertEqual(ran.stepDetail(isApp: false), "Updated")
    }

    // MARK: - Release notes

    func testHTMLSkipsHeadingsAndTakesTheFirstParagraph() {
        let html = """
        <h2>Meterkat 2.7.0</h2>
        <p>Every limit is now a <b>graph</b> &amp; a forecast.</p>
        <ul><li>New icon</li><li>Faster</li></ul>
        """
        XCTAssertEqual(ReleaseNotes.firstParagraph(html, format: .html), "Every limit is now a graph & a forecast.")
    }

    func testHTMLListAndBreaksAndEntities() {
        XCTAssertEqual(ReleaseNotes.firstParagraph("<ul><li>Fixes the&nbsp;menu bar&#8217;s icon</li><li>Two</li></ul>",
                                                   format: .html), "Fixes the menu bar’s icon")
        XCTAssertEqual(ReleaseNotes.firstParagraph("Line one<br>still one<br><br>Two", format: .html),
                       "Line one still one")
        XCTAssertEqual(ReleaseNotes.firstParagraph("<p>v2.7.0</p><p>What's new:</p><p>Real text</p>", format: .html),
                       "Real text")
    }

    func testMarkdownSkipsHeadingsAndStripsMarkup() {
        let markdown = """
        # Meterkat 2.7.0

        ## What's new

        Every limit is now a **graph**, see [the docs](https://example.com)
        for details.

        - New icon
        """
        XCTAssertEqual(ReleaseNotes.firstParagraph(markdown, format: .markdown),
                       "Every limit is now a graph, see the docs for details.")
        XCTAssertEqual(ReleaseNotes.firstParagraph("## Changes\n- `Fixed` a *crash*\n- Two", format: .markdown),
                       "Fixed a crash")
    }

    func testPlainTextTakesTheFirstBlock() {
        XCTAssertEqual(ReleaseNotes.firstParagraph("Version 2.7.0\n\nA new look.\nAnd graphs.\n\nMore.",
                                                   format: .plainText), "A new look. And graphs.")
    }

    func testLongNotesAreCutAtAWord() {
        let long = String(repeating: "word ", count: 80)
        let summary = ReleaseNotes.firstParagraph(long, format: .plainText)
        XCTAssertNotNil(summary)
        XCTAssertLessThanOrEqual(summary?.count ?? 0, ReleaseNotes.maxLength + 1)
        XCTAssertTrue(summary?.hasSuffix("word…") == true, summary ?? "")
    }

    func testEmptyNotesGiveNil() {
        XCTAssertNil(ReleaseNotes.firstParagraph("<h1>2.7.0</h1>", format: .html))
        XCTAssertNil(ReleaseNotes.firstParagraph("   ", format: .markdown))
    }

    func testFormatFromSparkleAndDownloads() {
        XCTAssertEqual(ReleaseNotes.Format(sparkleFormat: "plain-text"), .plainText)
        XCTAssertEqual(ReleaseNotes.Format(sparkleFormat: "html"), .html)
        XCTAssertEqual(ReleaseNotes.Format(sparkleFormat: nil), .html, "Sparkle's default")
        XCTAssertEqual(ReleaseNotes.Format(sparkleFormat: nil, mimeType: "text/markdown"), .markdown)
        XCTAssertEqual(ReleaseNotes.Format(sparkleFormat: nil, mimeType: nil,
                                           url: URL(string: "https://example.com/notes.md")), .markdown)
    }

    // MARK: - Build number

    func testBuildNumberRule() {
        XCTAssertEqual(UpdateFlow.buildNumber(forMarketingVersion: "2.6.3"), 20603)
        XCTAssertEqual(UpdateFlow.buildNumber(forMarketingVersion: "2.10.0"), 21000)
        XCTAssertEqual(UpdateFlow.buildNumber(forMarketingVersion: "3.0.0"), 30000)
        XCTAssertNil(UpdateFlow.buildNumber(forMarketingVersion: "2.6"))
        XCTAssertNil(UpdateFlow.buildNumber(forMarketingVersion: "2.100.0"))
        XCTAssertGreaterThan(UpdateFlow.buildNumber(forMarketingVersion: "2.10.0")!,
                             UpdateFlow.buildNumber(forMarketingVersion: "2.9.99")!)
    }

    /// project.yml: the Mac app and Mac widgets each set CURRENT_PROJECT_VERSION
    /// from their MARKETING_VERSION by the rule, so Sparkle sees every release as newer.
    func testProjectBuildNumbersFollowTheRule() throws {
        let project = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("project.yml")
        let text = try String(contentsOf: project, encoding: .utf8)
        for target in ["MeterkatMac", "MeterkatMacWidgets"] {
            let settings = try XCTUnwrap(targetBlock(target, in: text), target)
            let marketing = try XCTUnwrap(value("MARKETING_VERSION", in: settings), target)
            let build = try XCTUnwrap(value("CURRENT_PROJECT_VERSION", in: settings), target)
            XCTAssertEqual(Int(build), UpdateFlow.buildNumber(forMarketingVersion: marketing),
                           "\(target): MARKETING_VERSION \(marketing) needs CURRENT_PROJECT_VERSION "
                           + "\(UpdateFlow.buildNumber(forMarketingVersion: marketing).map(String.init) ?? "?")")
        }
    }

    /// The lines of one target under `targets:` (two-space indent), up to the next target.
    private func targetBlock(_ name: String, in yaml: String) -> String? {
        let lines = yaml.components(separatedBy: "\n")
        guard let start = lines.firstIndex(of: "  \(name):") else { return nil }
        let rest = lines[(start + 1)...]
        let end = rest.firstIndex { line in
            line.hasPrefix("  ") && !line.hasPrefix("   ") && !line.trimmingCharacters(in: .whitespaces).hasPrefix("#")
                || (!line.hasPrefix(" ") && !line.isEmpty)
        } ?? lines.endIndex
        return lines[(start + 1)..<end].joined(separator: "\n")
    }

    private func value(_ key: String, in block: String) -> String? {
        for line in block.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix(key + ":") else { continue }
            return trimmed.dropFirst(key.count + 1).trimmingCharacters(in: CharacterSet(charactersIn: " \""))
        }
        return nil
    }
}
