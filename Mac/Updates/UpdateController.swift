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
/// Every `SPUUserDriver` reply and acknowledgement is answered exactly once.
/// The update-found reply waits for the person's Update or Later (Sparkle's
/// own gentle reminders work the same way), unless the flow can't show the
/// offer, in which case it's dismissed at once. `dismissUpdateInstallation`
/// ends Sparkle's session, and a reply still held then is dropped with it.
///
/// Sparkle relaunches the app to finish installing, so the helper step runs
/// in the next process: `pendingBuildKey` carries the build being installed
/// across the relaunch, and `pendingHelperKey` keeps the helper step owed
/// until it succeeds or the person picks Later, across quits and crashes.
@MainActor
final class UpdateController: NSObject, ObservableObject {
    @Published private(set) var flow: UpdateFlow
    /// "Later" hides the popover banner until the next reminder; Settings
    /// still offers the update.
    @Published private(set) var bannerSnoozed = false
    /// Sparkle's error or the helper installer's message, for the meta line.
    @Published private(set) var errorDetail: String?
    @Published private(set) var canCheckForUpdates = false
    /// When Sparkle last looked for an update.
    @Published private(set) var lastChecked: Date?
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
    /// True while an app update waits on its helper step. Set at the first
    /// launch of the new build, cleared when the step succeeds, isn't needed,
    /// or the person picks Later on its failure.
    static let pendingHelperKey = "updateHelperPending"
    /// How long the reinstalled helper has to answer with the bundled version.
    static let helperVerifyTimeout: Duration = .seconds(20)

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
    /// True until the launch's pending helper step has been dealt with, so
    /// `reviewHelper` doesn't offer a helper-only update meanwhile.
    private var resuming = false
    private var observers: Set<AnyCancellable> = []

    /// The live controller. `startsUpdater` is false for render previews,
    /// which must not touch the network or schedule checks.
    init(model: CompanionModel, startsUpdater: Bool = true) {
        flow = UpdateFlow()
        automaticallyChecks = true
        self.model = model
        super.init()
        guard startsUpdater else { return }
        let defaults = UserDefaults.standard
        let running = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        let launch = UpdateFlow.launchState(installingBuild: defaults.string(forKey: Self.pendingBuildKey),
                                            helperPending: defaults.bool(forKey: Self.pendingHelperKey),
                                            runningBuild: running)
        // The helper step is recorded before the build key is spent, so a
        // quit in between never drops it.
        if launch.helperPending { defaults.set(true, forKey: Self.pendingHelperKey) }
        defaults.removeObject(forKey: Self.pendingBuildKey)
        resuming = launch.helperPending
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        self.updater = updater
        do {
            try updater.start()
        } catch {
            NSLog("Meterkat: the updater didn't start: %@", error.localizedDescription)
        }
        automaticallyChecks = updater.automaticallyChecksForUpdates
        lastChecked = updater.lastUpdateCheckDate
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
        Task { await resume(appJustInstalled: launch.appJustInstalled, helperPending: launch.helperPending) }
    }

    /// A fixed flow for `--render-updates`: no Sparkle, no model.
    init(preview flow: UpdateFlow, errorDetail: String? = nil, lastChecked: Date? = nil) {
        self.flow = flow
        self.errorDetail = errorDetail
        automaticallyChecks = true
        canCheckForUpdates = true
        self.lastChecked = lastChecked
        super.init()
    }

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
            // Opening it settles the offer, as Sparkle's own "Learn More" does.
            NSWorkspace.shared.open(infoOnlyURL)
            self.infoOnlyURL = nil
            if let reply = foundReply {
                foundReply = nil
                reply(.dismiss)
            }
            flow.handle(.offerClosed)
            reviewHelper()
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

    /// Closes the "all done", "up to date" or failure note. Later on a
    /// helper failure puts the helper step off: it isn't retried at the next
    /// launch, and a helper-only update is offered instead while it's out of date.
    func acknowledge() {
        if case .failed(.companion, _) = flow.phase {
            Self.clearPendingHelper()
            // Later means later: no helper-only banner straight away. Settings still offers it.
            bannerSnoozed = true
        }
        flow.handle(.acknowledged)
        errorDetail = nil
        reviewHelper()
    }

    // MARK: Background helper

    /// Turns down an offer whose reply is still held, before the helper
    /// step takes over the banner, so Sparkle's session never hangs.
    private func dismissHeldOffer() {
        guard let reply = foundReply else { return }
        foundReply = nil
        infoOnlyURL = nil
        reply(.dismiss)
    }

    /// At launch: runs, restores or finishes a helper step an app update left owed.
    private func resume(appJustInstalled: Bool, helperPending: Bool) async {
        defer {
            resuming = false
            reviewHelper()
        }
        guard helperPending else { return }
        flow.markAppUpdated()
        // Wait for the first answer from the companion (up to 15 s) to learn its version.
        for _ in 0..<30 {
            if let model, model.state != .connecting { break }
            try? await Task.sleep(for: .milliseconds(500))
        }
        // Only a live answer counts: a saved snapshot can show the new
        // version for a helper that has since stopped.
        let running = await Self.runningHelperVersion()
        switch UpdateFlow.resumeAction(appJustInstalled: appJustInstalled, helperPending: helperPending,
                                       helperInstalled: Launchd.isInstalled, runningVersion: running,
                                       bundledVersion: CompanionCLI.bundledVersion) {
        case .nothing:
            break
        case .run:
            runHelperStep()
        case .retry:
            // A quit or crash cut the last attempt short.
            dismissHeldOffer()
            errorDetail = UpdateFlow.helperInterruptedDetail
            flow.handle(.helperFailed)
        case .finished(let result):
            Self.clearPendingHelper()
            flow.handle(.helperNotNeeded(result))
        }
    }

    /// Offers or withdraws a helper-only update as the companion's reported version changes.
    private func reviewHelper() {
        // While a launch's pending helper step is being dealt with, it runs on its own instead.
        guard !resuming else { return }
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

    /// Reinstalls the companion from the copy in this app, waits
    /// until it answers with that version, then refreshes the usage model.
    private func runHelperStep() {
        guard helperTask == nil else { return }
        dismissHeldOffer()
        errorDetail = nil
        flow.handle(.helperStarted)
        helperTask = Task { [weak self] in
            await self?.performHelperStep()
            self?.helperTask = nil
        }
    }

    private func performHelperStep() async {
        guard let bundled = CompanionCLI.bundledVersion else {
            Self.clearPendingHelper()
            flow.handle(.helperNotNeeded(.notApplicable))
            return
        }
        do {
            try await CompanionCLI.install()
        } catch {
            errorDetail = error.localizedDescription
            flow.handle(.helperFailed)
            return
        }
        guard await waitForHelper(version: bundled) else {
            errorDetail = UpdateFlow.helperNotAnsweringDetail
            flow.handle(.helperFailed)
            return
        }
        Self.clearPendingHelper()
        // The snapshot's version must catch up too, or closing the note
        // would offer the helper update again.
        await refreshModel()
        flow.handle(.helperFinished)
    }

    /// Polls the companion's /health until it reports `version` or newer,
    /// for up to `helperVerifyTimeout`. The service restarts after install,
    /// so the first few tries usually find nothing listening.
    private func waitForHelper(version: String) async -> Bool {
        let deadline = ContinuousClock.now + Self.helperVerifyTimeout
        while true {
            let running = await Self.runningHelperVersion()
            if UpdateFlow.helperIsCurrent(runningVersion: running, bundledVersion: version) { return true }
            guard ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// A forced model refresh that isn't swallowed by one already in flight:
    /// `CompanionModel.refresh` returns at once while another runs, so that
    /// one is waited out first (up to 35 s, its own request limit).
    private func refreshModel() async {
        guard let model else { return }
        let deadline = ContinuousClock.now + .seconds(35)
        while model.isRefreshing, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(250))
        }
        await model.refresh(force: true)
    }

    private static let healthSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2
        config.timeoutIntervalForResource = 3
        return URLSession(configuration: config)
    }()

    /// The running companion's version from its unauthenticated /health,
    /// which answers at once (a cold /v1/usage can take ~25 s). Nil when
    /// nothing answers.
    private static func runningHelperVersion() async -> String? {
        let port = CompanionSettings.load()?.port ?? AppConstants.defaultPort
        guard let url = URL(string: "http://127.0.0.1:\(port)/health"),
              let (data, response) = try? await healthSession.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return json["version"] as? String
    }

    private static func clearPendingHelper() {
        UserDefaults.standard.removeObject(forKey: pendingHelperKey)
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
        lastChecked = updater?.lastUpdateCheckDate
        // The flow can't show an offer now (a download, install or helper
        // step is under way): turn it down at once so Sparkle isn't left
        // waiting. It offers it again at the next check.
        // While a launch's pending helper step is being resumed, the
        // helper comes first too: an app install now would race it.
        guard flow.acceptsOffer, !resuming, helperTask == nil else {
            reply(.dismiss)
            return
        }
        // A reply still held here belongs to a session Sparkle already tore
        // down (`dismissUpdateInstallation`), so it's dropped, not answered.
        foundReply = nil
        errorDetail = nil
        let wantsInstall = installWhenFound
        installWhenFound = false
        if appcastItem.isInformationOnlyUpdate {
            guard let infoURL = appcastItem.infoURL else {
                // Nothing to install and no page to send the person to.
                infoOnlyURL = nil
                reply(.dismiss)
                flow.handle(.noAppUpdate)
                return
            }
            infoOnlyURL = infoURL
        } else {
            infoOnlyURL = nil
        }
        offeredBuild = appcastItem.versionString
        if wantsInstall, infoOnlyURL == nil {
            flow.handle(.appUpdateFound(whatsNew: whatsNew(from: appcastItem), version: appcastItem.displayVersionString))
            reply(.install)
            return
        }
        foundReply = reply
        // A new reminder (scheduled or asked for) brings the banner back.
        bannerSnoozed = false
        flow.handle(.appUpdateFound(whatsNew: whatsNew(from: appcastItem), version: appcastItem.displayVersionString))
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {
        guard case .available(let offer) = flow.phase, offer.includesApp, offer.whatsNew == nil else { return }
        let encoding = downloadData.textEncodingName
            .map { CFStringConvertIANACharSetNameToEncoding($0 as CFString) }
            .flatMap { $0 == kCFStringEncodingInvalidId ? nil : String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding($0)) }
            ?? .utf8
        guard let text = String(data: downloadData.data, encoding: encoding) else { return }
        let format = ReleaseNotes.Format(sparkleFormat: nil, mimeType: downloadData.mimeType, url: downloadData.url)
        flow.handle(.appUpdateFound(whatsNew: ReleaseNotes.firstParagraph(text, format: format), version: offer.version))
    }

    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {
        // The offer stands without "What's new".
    }

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        lastChecked = updater?.lastUpdateCheckDate
        installWhenFound = false
        flow.handle(.noAppUpdate)
        acknowledgement()
        reviewHelper()
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        lastChecked = updater?.lastUpdateCheckDate
        installWhenFound = false
        // While the helper step runs, its progress owns the banner: a failed
        // background check mustn't replace it (or make offers acceptable).
        if helperTask != nil {
            NSLog("Meterkat: update check failed during the helper step: %@", error.localizedDescription)
            acknowledgement()
            return
        }
        errorDetail = error.localizedDescription
        flow.handle(.sparkleFailed)
        // Nothing on disk changed; the failure note stays until Try again or
        // close. A helper step still owed from an earlier update stays owed.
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
        lastChecked = updater?.lastUpdateCheckDate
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
