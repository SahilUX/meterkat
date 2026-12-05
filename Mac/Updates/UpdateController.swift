import AppKit
import Combine
import Sparkle

/// The Mac app's one update flow: Sparkle 2 updates the app, then the new
/// app updates the background helper (the companion) from its bundled copy.
///
/// Sparkle's stock windows never appear: this is its user driver, and the
/// popover banner and the Updates section in Settings draw `flow`. A
/// scheduled check that finds an update only sets `.available`.
///
/// Every `SPUUserDriver` reply and acknowledgement is called, so Sparkle never
/// waits on this object, except the update-found reply, which waits for the
/// person's Update or Later (Sparkle's own gentle reminders work the same way).
///
/// Sparkle relaunches the app to finish installing, so the helper step runs
/// in the next process: `pendingBuildKey` carries the build being installed
/// across the relaunch.
@MainActor
final class UpdateController: NSObject, ObservableObject {
    @Published private(set) var flow: UpdateFlow
    /// "Later" hides the popover banner until the next reminder; Settings
    /// still offers the update.
    @Published private(set) var bannerSnoozed = false
    /// Sparkle's error or the helper installer's message, for the meta line.
    @Published private(set) var errorDetail: String?
    @Published private(set) var canCheckForUpdates = false
    /// Bound to Sparkle's `automaticallyChecksForUpdates`.
    @Published var automaticallyChecks: Bool {
        didSet {
            guard let updater, updater.automaticallyChecksForUpdates != automaticallyChecks else { return }
            updater.automaticallyChecksForUpdates = automaticallyChecks
        }
    }

    /// The build (`CFBundleVersion`) Sparkle is installing. Set before the
    /// relaunch; read and cleared by the next launch.
    static let pendingBuildKey = "updateInProgress"

    private var updater: SPUUpdater?
    private weak var model: CompanionModel?
    /// The update-found reply, held until Update or Later.
    private var foundReply: ((SPUUserUpdateChoice) -> Void)?
    /// The build of the update on offer.
    private var offeredBuild: String?
    /// Set for an information-only release, which can't be installed here.
    private var infoOnlyURL: URL?
    /// Update after Later, and Try again, start a fresh check that installs
    /// what it finds without asking again.
    private var installWhenFound = false
    private var helperTask: Task<Void, Never>?
    /// The build Sparkle installed before relaunching into this process, if any.
    private var relaunchTarget: String?
    private var observers: Set<AnyCancellable> = []
    private let lastCheckedOverride: Date?

    /// The live controller. `startsUpdater` is false for render previews,
    /// which must not touch the network or schedule checks.
    init(model: CompanionModel, startsUpdater: Bool = true) {
        flow = UpdateFlow()
        automaticallyChecks = true
        lastCheckedOverride = nil
        self.model = model
        super.init()
        guard startsUpdater else { return }
        relaunchTarget = UserDefaults.standard.string(forKey: Self.pendingBuildKey)
        UserDefaults.standard.removeObject(forKey: Self.pendingBuildKey)
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        self.updater = updater
        do {
            try updater.start()
        } catch {
            NSLog("Meterkat: the updater didn't start: %@", error.localizedDescription)
        }
        automaticallyChecks = updater.automaticallyChecksForUpdates
        updater.publisher(for: \.canCheckForUpdates, options: [.initial, .new])
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in self?.canCheckForUpdates = value }
            .store(in: &observers)
        model.$snapshot
            .map { $0?.companionVersion }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reviewHelper() }
            .store(in: &observers)
        Task { await resumeAfterRelaunch() }
    }

    /// A fixed flow for `--render-updates`: no Sparkle, no model.
    init(preview flow: UpdateFlow, errorDetail: String? = nil, lastChecked: Date? = nil) {
        self.flow = flow
        self.errorDetail = errorDetail
        automaticallyChecks = true
        canCheckForUpdates = true
        lastCheckedOverride = lastChecked
        super.init()
    }

    /// When Sparkle last looked for an update.
    var lastChecked: Date? { lastCheckedOverride ?? updater?.lastUpdateCheckDate }

    // MARK: Actions

    /// "Check for Updates…" and "Check now".
    func checkNow() {
        guard let updater else { return }
        bannerSnoozed = false
        updater.checkForUpdates()
    }

    /// The one Update button: the app (then the helper), or the helper alone.
    func update() {
        bannerSnoozed = false
        guard case .available(let offer) = flow.phase else { return }
        guard offer.includesApp else {
            runHelperStep()
            return
        }
        if let infoOnlyURL {
            // An information-only release has no download; its page does.
            NSWorkspace.shared.open(infoOnlyURL)
            return
        }
        if let reply = foundReply {
            foundReply = nil
            reply(.install)
        } else {
            // The offer outlived its Sparkle session (Later): look again and
            // install what's found.
            installWhenFound = true
            updater?.checkForUpdates()
        }
    }

    /// Hides the banner. The app update is dismissed for now (Sparkle
    /// reminds again at the next scheduled check); Settings keeps offering it.
    func later() {
        bannerSnoozed = true
        if let reply = foundReply {
            foundReply = nil
            reply(.dismiss)
        }
    }

    /// Try again after a failure: only the step that failed runs again.
    func retry() {
        guard case .failed(let stage, _) = flow.phase else { return }
        errorDetail = nil
        switch stage {
        case .companion:
            runHelperStep()
        case .check:
            checkNow()
        case .download, .install:
            installWhenFound = true
            updater?.checkForUpdates()
        }
    }

    /// Closes the "all done", "up to date" or failure note.
    func acknowledge() {
        flow.handle(.acknowledged)
        errorDetail = nil
        reviewHelper()
    }

    // MARK: Background helper

    /// After Sparkle's relaunch: the saved flag says this launch is the
    /// update, so the helper step runs straight away.
    private func resumeAfterRelaunch() async {
        defer {
            relaunchTarget = nil
            reviewHelper()
        }
        guard let target = relaunchTarget else { return }
        let running = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        // The install didn't happen (cancelled, or failed before replacing the app).
        guard UpdateFlow.didInstall(target: target, runningBuild: running) else { return }
        flow.markAppUpdated()
        // Wait for the first answer from the companion (up to 15 s) to learn its version.
        for _ in 0..<30 {
            if let model, model.state != .connecting { break }
            try? await Task.sleep(for: .milliseconds(500))
        }
        switch helperAction(appJustUpdated: true) {
        case .run, .offer:
            runHelperStep()
        case .skip:
            flow.handle(.helperFinished)
        }
    }

    /// Offers or withdraws a helper-only update as the companion's reported version changes.
    private func reviewHelper() {
        // Right after an update the helper step runs on its own instead.
        guard relaunchTarget == nil else { return }
        switch helperAction(appJustUpdated: false) {
        case .offer: flow.handle(.helperOutdated)
        case .skip: flow.handle(.helperCurrent)
        case .run: break
        }
    }

    private func helperAction(appJustUpdated: Bool) -> UpdateFlow.HelperAction {
        UpdateFlow.helperAction(appJustUpdated: appJustUpdated, helperInstalled: Launchd.isInstalled,
                                runningVersion: model?.snapshot?.companionVersion,
                                bundledVersion: CompanionCLI.bundledVersion)
    }

    /// Reinstalls the companion from the copy in this app (what the old
    /// "Update to …" button did), then refreshes the usage model.
    private func runHelperStep() {
        guard helperTask == nil else { return }
        errorDetail = nil
        flow.handle(.helperStarted)
        helperTask = Task { [weak self] in
            do {
                try await CompanionCLI.install()
                // The service restarts; give it a moment before asking it again.
                try? await Task.sleep(for: .seconds(2))
                await self?.model?.refresh(force: true)
                self?.flow.handle(.helperFinished)
            } catch {
                self?.errorDetail = error.localizedDescription
                self?.flow.handle(.helperFailed)
            }
            self?.helperTask = nil
        }
    }

    private func savePendingBuild() {
        guard let offeredBuild else { return }
        UserDefaults.standard.set(offeredBuild, forKey: Self.pendingBuildKey)
    }

    private func whatsNew(from item: SUAppcastItem) -> String? {
        guard let description = item.itemDescription else { return nil }
        return ReleaseNotes.firstParagraph(description, format: .init(sparkleFormat: item.itemDescriptionFormat))
    }
}

// MARK: - SPUUserDriver

extension UpdateController: SPUUserDriver {
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        // SUEnableAutomaticChecks in Info.plist means Sparkle shouldn't ask;
        // if it does, the answer is the same: check daily, send no profile.
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        flow.handle(.checkStarted)
    }

    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState,
                         reply: @escaping (SPUUserUpdateChoice) -> Void) {
        // A reply still held from an earlier offer belongs to a finished session.
        foundReply = nil
        offeredBuild = appcastItem.versionString
        infoOnlyURL = appcastItem.isInformationOnlyUpdate ? appcastItem.infoURL : nil
        errorDetail = nil
        if installWhenFound, infoOnlyURL == nil {
            installWhenFound = false
            flow.handle(.appUpdateFound(whatsNew: whatsNew(from: appcastItem)))
            reply(.install)
            return
        }
        installWhenFound = false
        foundReply = reply
        // A new reminder (scheduled or asked for) brings the banner back.
        bannerSnoozed = false
        flow.handle(.appUpdateFound(whatsNew: whatsNew(from: appcastItem)))
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {
        guard case .available(let offer) = flow.phase, offer.includesApp, offer.whatsNew == nil else { return }
        let encoding = downloadData.textEncodingName
            .map { CFStringConvertIANACharSetNameToEncoding($0 as CFString) }
            .flatMap { $0 == kCFStringEncodingInvalidId ? nil : String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding($0)) }
            ?? .utf8
        guard let text = String(data: downloadData.data, encoding: encoding) else { return }
        let format = ReleaseNotes.Format(sparkleFormat: nil, mimeType: downloadData.mimeType, url: downloadData.url)
        flow.handle(.appUpdateFound(whatsNew: ReleaseNotes.firstParagraph(text, format: format)))
    }

    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {
        // The offer stands without "What's new".
    }

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        installWhenFound = false
        flow.handle(.noAppUpdate)
        acknowledgement()
        reviewHelper()
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        installWhenFound = false
        errorDetail = error.localizedDescription
        flow.handle(.sparkleFailed)
        // Nothing on disk changed; the failure note stays until Try again or close.
        UserDefaults.standard.removeObject(forKey: Self.pendingBuildKey)
        acknowledgement()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        flow.handle(.downloadStarted)
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        flow.handle(.expectedLength(expectedContentLength))
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        flow.handle(.receivedData(length))
    }

    func showDownloadDidStartExtractingUpdate() {
        flow.handle(.extractionStarted)
    }

    func showExtractionReceivedProgress(_ progress: Double) {
        flow.handle(.extractionProgress(progress))
    }

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        // The person already chose Update: install and relaunch now.
        flow.handle(.readyToInstall)
        savePendingBuild()
        reply(.install)
    }

    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool,
                              retryTerminatingApplication: @escaping () -> Void) {
        flow.handle(.installing)
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        acknowledgement()
    }

    func showUpdateInFocus() {
        bannerSnoozed = false
    }

    func dismissUpdateInstallation() {
        // The session is over, so a held reply is no longer valid. An offer
        // stays on screen and Update starts a fresh check.
        foundReply = nil
        flow.handle(.sparkleDismissed)
    }
}

// MARK: - SPUUpdaterDelegate

extension UpdateController: SPUUpdaterDelegate {
    /// Also covers an update Sparkle installs when the app quits.
    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        UserDefaults.standard.set(item.versionString, forKey: Self.pendingBuildKey)
    }
}
