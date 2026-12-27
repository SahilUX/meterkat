import Foundation

/// The Mac app's update flow without Sparkle: the state machine the update
/// views draw, the decision to update the background helper (the companion)
/// after the app, release notes boiled down to one plain paragraph, and the
/// build-number rule Sparkle compares. `Mac/Updates/UpdateController.swift`
/// feeds it Sparkle's callbacks; `tests/SharedTests/UpdateFlowTests.swift`
/// covers it.
///
/// User-facing words here never mention version numbers or "companion": the
/// companion is "the background helper".
struct UpdateFlow: Equatable {
    /// Which part of the flow failed.
    enum Stage: Equatable {
        /// A check the person started couldn't reach the update feed.
        case check
        case download
        case install
        /// The background helper (companion) didn't update.
        case companion
    }

    /// What's on offer when `phase` is `.available`.
    struct Offer: Equatable {
        /// The release's first paragraph, plain text. Nil for a helper-only update.
        var whatsNew: String?
        /// False when only the background helper is out of date.
        var includesApp: Bool
        var version: String? = nil
    }

    /// How the background helper step ended, for the finished note.
    enum HelperResult: Equatable {
        /// The step reinstalled it and it answered with the bundled version.
        case updated
        /// It already ran the bundled version; nothing to do.
        case alreadyCurrent
        /// It isn't set up on this Mac (no LaunchAgent), so there's no step.
        case notApplicable
    }

    enum Phase: Equatable {
        case idle
        case checking
        case upToDate
        case available(Offer)
        /// Progress from 0 to 1, or nil while the size isn't known.
        case downloading(progress: Double?)
        case extracting
        case readyToInstall
        case installing
        case companionUpdating
        case allDone
        case failed(stage: Stage, message: String)
    }

    /// What Sparkle, the person or the helper step reports.
    enum Event: Equatable {
        /// A check the person started (Check now, Update after Later, Try again).
        case checkStarted
        /// Sparkle found a newer app.
        case appUpdateFound(whatsNew: String?, version: String? = nil)
        /// A check the person started found nothing newer.
        case noAppUpdate
        case downloadStarted
        case expectedLength(UInt64)
        case receivedData(UInt64)
        case extractionStarted
        case extractionProgress(Double)
        case readyToInstall
        case installing
        /// Sparkle reported an error to the person.
        case sparkleFailed
        /// Sparkle tore its session down (finished, cancelled or dismissed).
        case sparkleDismissed
        /// The background helper is out of date and no app update is pending.
        case helperOutdated
        /// The background helper matches the app again (updated elsewhere).
        case helperCurrent
        case helperStarted
        /// The helper step ran and the helper answered with the bundled version.
        case helperFinished
        /// The app update needed no helper step (`result` is never `.updated`).
        case helperNotNeeded(HelperResult)
        /// The helper step failed, didn't answer with the new version in
        /// time, or was interrupted by a quit.
        case helperFailed
        /// The offer went away without an install (an information-only
        /// release's page was opened).
        case offerClosed
        /// The person closed the "all done", "up to date" or failure note.
        /// Nothing changes on disk; a failed step can start again later.
        case acknowledged
    }

    private(set) var phase: Phase = .idle
    /// Bytes Sparkle expects and has received for the current download.
    private(set) var expectedBytes: UInt64 = 0
    private(set) var receivedBytes: UInt64 = 0
    /// True once the app itself has been updated in this flow, so a helper
    /// failure says the app is fine and the progress list shows it done.
    private(set) var appUpdated = false
    /// Set once the helper step ends with `.allDone`.
    private(set) var helperResult: HelperResult?

    init(phase: Phase = .idle, appUpdated: Bool = false, helperResult: HelperResult? = nil) {
        self.phase = phase
        self.appUpdated = appUpdated
        self.helperResult = helperResult
    }

    // MARK: Messages

    static let downloadFailedMessage = "Couldn't download the update. Check your connection and try again."
    static let checkFailedMessage = "Couldn't check for updates. Check your connection and try again."
    static let installFailedMessage = "Couldn't install the update. Try again."
    static let helperFailedAfterAppMessage = "Meterkat is updated, but its background helper isn't yet."
    static let helperFailedMessage = "Couldn't update the background helper. Try again."
    /// The meta line when the reinstalled helper doesn't answer with the new version in time.
    static let helperNotAnsweringDetail = "It didn't restart with the new version in time."
    /// The meta line when a helper step was cut short by a quit.
    static let helperInterruptedDetail = "The last try didn't finish."

    // MARK: Transitions

    mutating func handle(_ event: Event) {
        switch event {
        case .checkStarted:
            guard !isWorking else { return }
            phase = .checking
        case .appUpdateFound(let whatsNew, let version):
            // Never interrupts a download or install already under way.
            guard acceptsOffer else { return }
            phase = .available(Offer(whatsNew: whatsNew, includesApp: true, version: version))
        case .noAppUpdate:
            if phase == .checking || phase == .idle { phase = .upToDate }
        case .downloadStarted:
            expectedBytes = 0
            receivedBytes = 0
            phase = .downloading(progress: nil)
        case .expectedLength(let length):
            expectedBytes = length
            if case .downloading = phase { phase = .downloading(progress: downloadProgress) }
        case .receivedData(let length):
            receivedBytes += length
            if case .downloading = phase { phase = .downloading(progress: downloadProgress) }
        case .extractionStarted, .extractionProgress:
            phase = .extracting
        case .readyToInstall:
            phase = .readyToInstall
        case .installing:
            phase = .installing
        case .sparkleFailed:
            phase = .failed(stage: failingStage, message: Self.message(for: failingStage, appUpdated: appUpdated))
        case .sparkleDismissed:
            // Sparkle ends its session after every outcome. Only an
            // unfinished Sparkle step goes back to idle; results, offers and
            // the helper step stay on screen.
            switch phase {
            case .checking, .downloading, .extracting, .readyToInstall, .installing:
                phase = .idle
            default:
                break
            }
        case .helperOutdated:
            switch phase {
            case .idle, .upToDate:
                phase = .available(Offer(whatsNew: nil, includesApp: false))
            default:
                break
            }
        case .helperCurrent:
            if case .available(let offer) = phase, !offer.includesApp { phase = .idle }
        case .helperStarted:
            helperResult = nil
            phase = .companionUpdating
        case .helperFinished:
            helperResult = .updated
            phase = .allDone
        case .helperNotNeeded(let result):
            helperResult = result
            phase = .allDone
        case .helperFailed:
            phase = .failed(stage: .companion, message: Self.message(for: .companion, appUpdated: appUpdated))
        case .offerClosed:
            if case .available = phase { phase = .idle }
        case .acknowledged:
            switch phase {
            case .allDone, .upToDate, .failed:
                phase = .idle
                appUpdated = false
                helperResult = nil
            default:
                break
            }
        }
    }

    /// Whether an update Sparkle found can be shown now. When it can't (a
    /// download, install or helper step is under way), the controller
    /// answers Sparkle's offer with "dismiss" straight away instead of
    /// holding it.
    var acceptsOffer: Bool {
        !isWorking || phase == .checking
    }

    /// Records that this launch is the updated app, before the helper step.
    mutating func markAppUpdated() {
        appUpdated = true
    }

    /// Sparkle is checking, downloading or installing, or the helper is updating.
    var isWorking: Bool {
        switch phase {
        case .checking, .downloading, .extracting, .readyToInstall, .installing, .companionUpdating:
            return true
        default:
            return false
        }
    }

    private var downloadProgress: Double? {
        guard expectedBytes > 0 else { return nil }
        return min(1, Double(receivedBytes) / Double(expectedBytes))
    }

    /// Which step an error from Sparkle belongs to, from where the flow was.
    private var failingStage: Stage {
        switch phase {
        case .checking, .idle, .upToDate: return .check
        case .available, .downloading: return .download
        case .extracting, .readyToInstall, .installing: return .install
        case .companionUpdating: return .companion
        case .allDone: return .install
        case .failed(let stage, _): return stage
        }
    }

    static func message(for stage: Stage, appUpdated: Bool) -> String {
        switch stage {
        case .check: return checkFailedMessage
        case .download: return downloadFailedMessage
        case .install: return installFailedMessage
        case .companion: return appUpdated ? helperFailedAfterAppMessage : helperFailedMessage
        }
    }

    // MARK: Steps

    /// One row of the two-step progress list.
    enum StepStatus: Equatable {
        case waiting
        /// Progress from 0 to 1, or nil when it can't be measured.
        case inProgress(Double?)
        case done
        case failed
        /// There's nothing to do for this step (the helper isn't set up here).
        case notApplicable
    }

    /// The "Meterkat" row.
    var appStep: StepStatus {
        switch phase {
        case .idle, .checking, .upToDate:
            return appUpdated ? .done : .waiting
        case .available(let offer):
            return offer.includesApp ? .waiting : .done
        case .downloading(let progress):
            return .inProgress(progress)
        case .extracting, .readyToInstall, .installing:
            return .inProgress(nil)
        case .companionUpdating, .allDone:
            return .done
        case .failed(let stage, _):
            return stage == .companion ? .done : .failed
        }
    }

    /// The "Background helper" row.
    var helperStep: StepStatus {
        switch phase {
        case .companionUpdating: return .inProgress(nil)
        case .allDone: return helperResult == .notApplicable ? .notApplicable : .done
        case .failed(.companion, _): return .failed
        default: return .waiting
        }
    }

    /// The meta line under the app (`isApp`) or helper row.
    func stepDetail(isApp: Bool) -> String {
        let status = isApp ? appStep : helperStep
        switch status {
        case .waiting: return "Waiting"
        case .done:
            if isApp { return appUpdated ? "Updated" : "Up to date" }
            return helperResult == .alreadyCurrent ? "Up to date" : "Updated"
        case .failed: return "Didn't finish"
        case .notApplicable: return "Not set up on this Mac"
        case .inProgress(let progress):
            guard isApp else { return "Updating…" }
            switch phase {
            case .downloading:
                guard let progress else { return "Downloading…" }
                return "Downloading… \(Int((progress * 100).rounded(.down)))%"
            case .extracting: return "Preparing…"
            case .readyToInstall, .installing: return "Installing and restarting…"
            default: return "Updating…"
            }
        }
    }

    // MARK: Background helper decision

    enum HelperAction: Equatable {
        /// Nothing to do: not installed here, nothing bundled, or already current.
        case skip
        /// Update it now, as the second step of an app update.
        case run
        /// Offer an Update button for the helper alone.
        case offer
    }

    /// Whether to update the background helper.
    /// - Parameters:
    ///   - appJustUpdated: this launch follows an app update (the saved flag).
    ///   - helperInstalled: the companion's LaunchAgent exists on this Mac.
    ///   - runningVersion: the version the running companion reports, nil when it isn't answering.
    ///   - bundledVersion: the companion copy inside this app.
    static func helperAction(appJustUpdated: Bool, helperInstalled: Bool,
                             runningVersion: String?, bundledVersion: String?) -> HelperAction {
        guard helperInstalled, let bundledVersion else { return .skip }
        let outdated: Bool
        if let runningVersion {
            outdated = isVersion(bundledVersion, newerThan: runningVersion)
        } else {
            // Not answering: reinstalling after an app update also restarts it.
            // Without one, there's nothing to compare and the status banner covers it.
            outdated = appJustUpdated
        }
        guard outdated else { return .skip }
        return appJustUpdated ? .run : .offer
    }

    /// What to do at launch about a helper step that follows an app update.
    enum ResumeAction: Equatable {
        /// No app update is waiting on the helper.
        case nothing
        /// This launch is the update: run the helper step now.
        case run
        /// An earlier attempt was cut short (quit or crash): show the
        /// helper failure with Try again.
        case retry
        /// No step is needed; the flow finishes with this result.
        case finished(HelperResult)
    }

    /// The helper step's fate at launch.
    /// - Parameters:
    ///   - appJustInstalled: this launch is the build Sparkle was installing.
    ///   - helperPending: an earlier launch updated the app and its helper
    ///     step hasn't succeeded or been put off with Later.
    ///   - helperInstalled: the companion's LaunchAgent exists on this Mac.
    ///   - runningVersion: the version the running companion reports, nil when it isn't answering.
    ///   - bundledVersion: the companion copy inside this app.
    static func resumeAction(appJustInstalled: Bool, helperPending: Bool, helperInstalled: Bool,
                             runningVersion: String?, bundledVersion: String?) -> ResumeAction {
        guard appJustInstalled || helperPending else { return .nothing }
        guard helperInstalled, let bundledVersion else { return .finished(.notApplicable) }
        if helperIsCurrent(runningVersion: runningVersion, bundledVersion: bundledVersion) {
            return .finished(.alreadyCurrent)
        }
        // Older or not answering. Offline after an interrupted attempt is
        // still a step to retry, not something to drop.
        return appJustInstalled ? .run : .retry
    }

    /// The saved update keys at launch. `installingBuild` is the build
    /// Sparkle was installing before it relaunched; when this launch is that
    /// build, the helper step becomes pending (and stays so until it
    /// succeeds or the person picks Later), and the build key is spent.
    static func launchState(installingBuild: String?, helperPending: Bool,
                            runningBuild: String) -> (appJustInstalled: Bool, helperPending: Bool) {
        let installed = installingBuild.map { didInstall(target: $0, runningBuild: runningBuild) } ?? false
        return (installed, helperPending || installed)
    }

    /// True when the running helper reports the bundled version (or newer).
    static func helperIsCurrent(runningVersion: String?, bundledVersion: String) -> Bool {
        guard let runningVersion else { return false }
        return !isVersion(bundledVersion, newerThan: runningVersion)
    }

    /// Numeric dotted-version comparison ("2.10.0" is newer than "2.9.9").
    static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        candidate.compare(current, options: .numeric) == .orderedDescending
    }

    /// Whether this launch is the update the saved flag asked for: the
    /// running build is at least the one Sparkle was installing.
    static func didInstall(target: String, runningBuild: String) -> Bool {
        runningBuild.compare(target, options: .numeric) != .orderedAscending
    }

    // MARK: Build number

    /// The Mac app's `CFBundleVersion`, which Sparkle compares: major * 10000
    /// + minor * 100 + patch, so 2.6.3 is 20603. Nil for a version that isn't
    /// three numbers or has a minor or patch over 99.
    static func buildNumber(forMarketingVersion version: String) -> Int? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, let major = parts[0], let minor = parts[1], let patch = parts[2],
              major >= 0, (0...99).contains(minor), (0...99).contains(patch) else { return nil }
        return major * 10_000 + minor * 100 + patch
    }
}

// MARK: - Release notes

/// Turns release notes (HTML, Markdown or plain text) into the one plain
/// paragraph shown after "What's new:".
enum ReleaseNotes {
    enum Format: Equatable {
        case html
        case markdown
        case plainText

        /// From Sparkle's `itemDescriptionFormat` or a download's MIME type.
        /// Sparkle's own default is HTML.
        init(sparkleFormat: String?, mimeType: String? = nil, url: URL? = nil) {
            let hint = (sparkleFormat ?? mimeType ?? "").lowercased()
            let ext = url?.pathExtension.lowercased() ?? ""
            if hint.contains("markdown") || ext == "md" || ext == "markdown" {
                self = .markdown
            } else if hint.contains("plain") || ext == "txt" {
                self = .plainText
            } else {
                self = .html
            }
        }
    }

    /// Longest summary shown; longer text is cut at a word with "…".
    static let maxLength = 180

    /// The first real paragraph as plain text, or nil when there's none.
    /// Headings, and lines that are only a version or "What's new", are
    /// skipped, so the summary never leads with version jargon.
    static func firstParagraph(_ notes: String, format: Format) -> String? {
        let paragraphs: [String]
        switch format {
        case .html: paragraphs = htmlParagraphs(notes)
        case .markdown: paragraphs = markdownParagraphs(notes)
        case .plainText: paragraphs = plainParagraphs(notes)
        }
        guard let first = paragraphs.map(collapseWhitespace).first(where: { !$0.isEmpty && !isBoilerplate($0) })
        else { return nil }
        return truncate(first)
    }

    // MARK: HTML

    private static func htmlParagraphs(_ html: String) -> [String] {
        var text = html
        // Drop things that never hold prose, with their contents.
        for tag in ["head", "style", "script", "title", "h1", "h2", "h3", "h4", "h5", "h6"] {
            text = text.replacingOccurrences(
                of: "<\(tag)\\b[^>]*>[\\s\\S]*?</\(tag)\\s*>", with: "\n\n",
                options: [.regularExpression, .caseInsensitive])
        }
        text = text.replacingOccurrences(of: "<!--[\\s\\S]*?-->", with: "", options: .regularExpression)
        // Block boundaries become paragraph breaks.
        text = text.replacingOccurrences(
            of: "</?(p|div|li|ul|ol|blockquote|section|article|table|tr|pre|dl|dt|dd|hr|body|html)\\b[^>]*>",
            with: "\n\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "(<br\\s*/?>\\s*){2,}", with: "\n\n",
                                         options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<br\\s*/?>", with: " ", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return splitParagraphs(decodeEntities(text))
    }

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let named = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&apos;": "'", "&#39;": "'",
                     "&nbsp;": " ", "&mdash;": "—", "&ndash;": "–", "&hellip;": "…", "&rsquo;": "’",
                     "&lsquo;": "‘", "&rdquo;": "”", "&ldquo;": "“", "&middot;": "·"]
        var result = ""
        var rest = Substring(text)
        while let amp = rest.firstIndex(of: "&") {
            result += rest[..<amp]
            let tail = rest[amp...]
            guard let semi = tail.prefix(10).firstIndex(of: ";") else {
                result += "&"
                rest = tail.dropFirst()
                continue
            }
            let entity = String(tail[...semi])
            if let value = named[entity] {
                result += value
            } else if entity.hasPrefix("&#"), let scalar = numericEntity(entity) {
                result.unicodeScalars.append(scalar)
            } else {
                result += entity
            }
            rest = tail[tail.index(after: semi)...]
        }
        return result + rest
    }

    private static func numericEntity(_ entity: String) -> Unicode.Scalar? {
        let body = entity.dropFirst(2).dropLast()
        let value = body.lowercased().hasPrefix("x") ? UInt32(body.dropFirst(), radix: 16) : UInt32(body)
        return value.flatMap(Unicode.Scalar.init)
    }

    // MARK: Markdown

    private static func markdownParagraphs(_ markdown: String) -> [String] {
        var paragraphs: [String] = []
        var current: [String] = []
        var inFence = false
        func flush() {
            if !current.isEmpty { paragraphs.append(current.joined(separator: " ")) }
            current = []
        }
        for rawLine in markdown.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                inFence.toggle()
                flush()
                continue
            }
            if inFence { continue }
            if line.isEmpty || line.hasPrefix("#") || isRule(line) {
                flush()
                continue
            }
            // Each list item stands alone.
            if let item = listItem(line) {
                flush()
                current = [item]
                flush()
                continue
            }
            current.append(line.hasPrefix(">") ? String(line.drop { $0 == ">" || $0 == " " }) : line)
        }
        flush()
        return paragraphs.map(stripInlineMarkdown)
    }

    private static func isRule(_ line: String) -> Bool {
        let compact = line.replacingOccurrences(of: " ", with: "")
        return compact.count >= 3 && Set(compact).count == 1 && "-*_=".contains(compact.first!)
    }

    private static func listItem(_ line: String) -> String? {
        if let range = line.range(of: "^([-*+]|\\d+[.)])\\s+", options: .regularExpression) {
            return String(line[range.upperBound...])
        }
        return nil
    }

    private static func stripInlineMarkdown(_ text: String) -> String {
        var result = text
        // Images go, links keep their text.
        result = result.replacingOccurrences(of: "!\\[[^\\]]*\\]\\([^)]*\\)", with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: "\\[([^\\]]*)\\]\\([^)]*\\)", with: "$1", options: .regularExpression)
        result = result.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for marker in ["**", "__", "~~", "`"] {
            result = result.replacingOccurrences(of: marker, with: "")
        }
        result = result.replacingOccurrences(of: "(^|\\s)[*_]([^*_\\s][^*_]*)[*_](?=\\s|[.,;:!?]|$)", with: "$1$2",
                                             options: .regularExpression)
        return decodeEntities(result)
    }

    // MARK: Plain text

    private static func plainParagraphs(_ text: String) -> [String] {
        splitParagraphs(text).map { paragraph in
            listItem(paragraph.trimmingCharacters(in: .whitespaces)) ?? paragraph
        }
    }

    // MARK: Helpers

    private static func splitParagraphs(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func collapseWhitespace(_ text: String) -> String {
        text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// "v2.7.0", "Version 2.7.0", "Meterkat 2.7.0", "What's new", "Changes:".
    private static func isBoilerplate(_ paragraph: String) -> Bool {
        let lowered = paragraph.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ":.- "))
        if ["what's new", "what’s new", "whats new", "changes", "changelog", "release notes", "highlights"]
            .contains(lowered) { return true }
        return lowered.range(of: "^(meterkat\\s+)?(version\\s+)?v?\\d+(\\.\\d+)+(\\s*\\(.*\\))?$",
                             options: .regularExpression) != nil
    }

    private static func truncate(_ text: String) -> String {
        guard text.count > maxLength else { return text }
        let cut = text.prefix(maxLength)
        let atWord = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return atWord.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-–—")) + "…"
    }
}
