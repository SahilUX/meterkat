import SwiftUI
import UIKit
import UserNotifications

/// The steps of the first-run walkthrough, in order: introduce the instrument
/// and say where data stays, set up the companion, pair with confirmation,
/// allow alerts, choose providers, then the first reading.
enum OnboardingStep: Int, CaseIterable {
    case welcome
    case companion
    case pair
    case notifications
    case providers
    case reading
}

/// First-run walkthrough. White ground, the title face, one ink primary
/// button pinned full width at the bottom and plain secondary actions.
/// Presented as a full-screen cover from `RootView`; steps only advance with
/// the buttons. "Try with sample data" is reachable before pairing.
struct OnboardingView: View {
    @EnvironmentObject private var store: UsageStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @StateObject private var pairing = PairingModel()
    @State private var step: OnboardingStep = .welcome
    @State private var movingForward = true
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var showScanner = false
    @State private var scannedLink: CompanionConfig?
    /// Providers get switched on to match the paired computer only once.
    @State private var didPresetProviders = false

    init() {
        #if DEBUG
        // `-MeterkatDebugScreen onboarding.pair` opens a later step for visual QA.
        if let screen = DebugLaunch.screen, screen.hasPrefix("onboarding."),
           let debugStep = OnboardingStep.allCases.first(where: { "onboarding.\($0)" == screen }) {
            _step = State(initialValue: debugStep)
        }
        #endif
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if typeSize.isAccessibilitySize {
                // Large text: the step count gets its own line, so it never runs into Back.
                stepCount
                    .frame(maxWidth: DuoColumn.width, alignment: .leading)
                    .fittingBesideFold(maxWidth: DuoColumn.width)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
            }
            ZStack {
                stepContent
                    .id(step)
                    .transition(transition)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }
        .clearsWindowControls()
        .background(Brand.ground)
        .brandContext(.phone)
        .tint(Brand.ink)
        .pinnedPrimaryAction(LocalizedStringKey(primaryTitle), isEnabled: primaryEnabled, action: primaryAction) {
            secondaryActions
        }
        .interactiveDismissDisabled()
        .task { await refreshNotificationStatus() }
        .confirmsPairingAddition(store)
        // Pair once the scanner has closed: the "Replace saved computer?" alert can't open over a closing sheet.
        .fullScreenCover(isPresented: $showScanner, onDismiss: {
            guard let link = scannedLink else { return }
            scannedLink = nil
            pairing.adopt(link, store: store)
        }) {
            QRScannerSheet { scannedLink = $0 }
        }
        .onChange(of: scenePhase) { _, phase in
            // Picks up a change made in iOS Settings.
            if phase == .active { Task { await refreshNotificationStatus() } }
        }
        .onChange(of: store.config) { _, config in
            // A pairing link opened while onboarding is up (e.g. from the Camera app).
            // The Pair step always reflects the saved config, even if it's behind us.
            guard let config, config != pairing.config else { return }
            if step.rawValue < OnboardingStep.pair.rawValue { go(to: .pair) }
            // go(to:) may already have picked it up.
            if config != pairing.config { pairing.adopt(config, store: store, announce: false) }
        }
        .onChange(of: store.snapshot) { _, _ in
            // The first fetch can land after the Providers step is already up.
            if step == .providers { presetProviders() }
        }
        .onChange(of: store.pairingMessage) { _, message in
            // The Pair step shows the outcome, so don't leave an alert waiting behind the cover.
            guard let message, step.rawValue <= OnboardingStep.pair.rawValue else { return }
            store.pairingMessage = nil
            pairing.message = message
        }
        .onChange(of: step) { _, step in pairing.isPastPairStep = step.rawValue > OnboardingStep.pair.rawValue }
        .alert(
            "Pairing",
            isPresented: Binding(
                get: { store.pairingMessage != nil && step.rawValue > OnboardingStep.pair.rawValue },
                set: { if !$0 { store.pairingMessage = nil } }
            ),
            actions: { Button("OK", role: .cancel) {} },
            message: { Text(store.pairingMessage ?? "") }
        )
    }

    private var transition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .move(edge: movingForward ? .trailing : .leading).combined(with: .opacity),
            removal: .move(edge: movingForward ? .leading : .trailing).combined(with: .opacity)
        )
    }

    // MARK: Chrome

    /// Back on the left, where it always is; the step count in the middle; Close on the
    /// right once onboarding has been finished before.
    private var header: some View {
        HStack(spacing: 8) {
            Button {
                go(to: OnboardingStep(rawValue: step.rawValue - 1) ?? .welcome)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                    Text("Back")
                }
                .frame(minWidth: 44, minHeight: 44, alignment: .leading)
            }
            .buttonStyle(PlainActionStyle())
            .opacity(step == .welcome ? 0 : 1)
            .disabled(step == .welcome)
            .accessibilityHidden(step == .welcome)

            Spacer(minLength: 0)

            if SharedStore.hasCompletedOnboarding || store.isDemo {
                // Reopened from Settings or the dashboard: no need to step through to the end.
                Button("Close") { store.showOnboarding = false }
                    .buttonStyle(PlainActionStyle())
                    .frame(minWidth: 44, alignment: .trailing)
            } else {
                Color.clear.frame(width: 44, height: 44)
            }
        }
        .overlay {
            // Centred on the screen, whatever sits at either end, and beside a Duo's fold.
            if !typeSize.isAccessibilitySize {
                stepCount
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .avoidingFold()
                    .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, 16)
    }

    private var stepCount: some View {
        Text("Step \(step.rawValue + 1) of \(OnboardingStep.allCases.count)")
            .brandFont(.meta)
            .foregroundStyle(Brand.inkSecondary)
    }

    @ViewBuilder
    private var stepContent: some View {
        switch step {
        case .welcome: WelcomeStep()
        case .companion: CompanionStep()
        case .pair: PairStep(pairing: pairing)
        case .notifications: NotificationsStep(status: notificationStatus)
        case .providers: ProvidersStep()
        case .reading: ReadingStep(connected: pairing.isConnected || store.isPaired)
        }
    }

    // MARK: Actions

    private var primaryTitle: String {
        switch step {
        case .welcome: return "Get started"
        case .companion: return "Continue"
        case .pair:
            if pairing.isChecking { return "Checking the connection" }
            return pairing.isConnected ? "Continue" : "Scan pairing code"
        case .notifications: return "Continue"
        case .providers: return "Continue"
        case .reading: return "Open Meterkat"
        }
    }

    private var primaryEnabled: Bool {
        !(step == .pair && pairing.isChecking)
    }

    @ViewBuilder
    private var secondaryActions: some View {
        VStack(spacing: 0) {
            switch step {
            case .welcome:
                if store.canStartDemo, !pairing.isChecking, !pairing.isRedeeming {
                    Button("Try with sample data") { store.startDemo() }
                        .buttonStyle(PlainActionStyle())
                }
            case .pair:
                if !pairing.isConnected {
                    // Not mid-check: the answer decides whether there are real numbers to show.
                    if store.canStartDemo, !pairing.isChecking, !pairing.isRedeeming {
                        Button("Try with sample data") { store.startDemo() }
                            .buttonStyle(PlainActionStyle())
                    }
                    Button("Skip for now", action: next)
                        .buttonStyle(PlainActionStyle())
                }
            case .notifications:
                if notificationStatus == .notDetermined {
                    Button("Not now", action: next)
                        .buttonStyle(PlainActionStyle())
                }
            case .companion, .providers, .reading:
                EmptyView()
            }
        }
    }

    private func primaryAction() {
        switch step {
        case .pair where !pairing.isConnected:
            showScanner = true
        case .notifications where notificationStatus == .notDetermined:
            Task {
                await NotificationManager.requestAuthorization()
                await refreshNotificationStatus()
            }
        case .reading:
            store.completeOnboarding()
        default:
            next()
        }
    }

    // MARK: Navigation

    private func next() {
        guard let following = OnboardingStep(rawValue: step.rawValue + 1) else { return }
        go(to: following)
    }

    private func go(to target: OnboardingStep) {
        guard target != step else { return }
        movingForward = target.rawValue > step.rawValue
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.45, dampingFraction: 0.9)) { step = target }
        if target == .pair, pairing.config == nil, let config = store.config, config.isComplete {
            // Already paired (e.g. onboarding reopened from Settings): show the current status.
            pairing.adopt(config, store: store, announce: false)
        }
        if target == .providers { presetProviders() }
    }

    /// Turns on the providers the paired computer has usage for, and off the
    /// ones it isn't signed in to, has no plan for or doesn't report. A
    /// provider whose fetch failed stays on: the error is usually transient.
    /// Skipped once the user has changed any provider setting.
    private func presetProviders() {
        guard !didPresetProviders, pairing.isConnected, let snapshot = store.snapshot,
              store.settings.providers.isEmpty
        else { return }
        didPresetProviders = true
        var settings = store.settings
        for provider in ProviderID.allCases {
            settings[provider].enabled = snapshot.provider(provider).map { $0.isOK || $0.status == "error" } ?? false
        }
        store.updateSettings(settings)
    }

    private func refreshNotificationStatus() async {
        let status = await NotificationManager.authorizationStatus()
        withAnimation { notificationStatus = status }
    }
}

// MARK: - Pairing model

/// Probes each route of a config and keeps per-route status for the Pair
/// step. Lives for the whole walkthrough so results survive Back/Continue.
@MainActor
final class PairingModel: ObservableObject {
    enum Status: Equatable {
        case checking
        case connected
        case failed(String)
    }

    struct RouteResult: Identifiable {
        var route: CompanionRoute
        var status: Status
        var id: CompanionRoute.Kind { route.kind }
    }

    @Published private(set) var config: CompanionConfig?
    @Published private(set) var results: [RouteResult] = []
    @Published private(set) var host: String?
    /// Problems not tied to a route, e.g. an invalid clipboard link.
    @Published var message: String?

    // Manual entry fields; filled in from whatever config was adopted last.
    @Published var localURL = ""
    @Published var remoteURL = ""
    @Published var token = ""

    private var probeTask: Task<Void, Never>?
    /// A one-time code is on its way. A second link would cancel it after the companion may have used it.
    @Published private(set) var isRedeeming = false
    /// Whether `config` came from a link rather than the typed fields.
    private var fromLink = true
    /// The user skipped ahead, so a result needs an alert.
    var isPastPairStep = false

    var isChecking: Bool { results.contains { $0.status == .checking } }
    var isConnected: Bool { results.contains { $0.status == .connected } }
    var hasFailures: Bool { results.contains { if case .failed = $0.status { return true } else { return false } } }

    var canConnectManually: Bool {
        CompanionConfig(localURL: localURL, remoteURL: remoteURL, token: token).isComplete
    }

    /// Redeems a one-time code, or tests every route at once and then saves the config if it connects.
    /// `announce` plays the result's haptic: not for a status check, nor for a link that
    /// `UsageStore.acceptPairing` already answers for.
    func adopt(_ newConfig: CompanionConfig, store: UsageStore, fromLink: Bool = true, announce: Bool = true) {
        guard newConfig.isComplete else {
            message = "Add a token and at least one address."
            return
        }
        guard !isRedeeming else { return }
        guard newConfig.pairingCode != nil else {
            self.fromLink = fromLink
            return check(newConfig, store: store, announce: announce)
        }
        message = "Redeeming one-time pairing code…"
        probeTask?.cancel()
        let isSaved = store.clients.contains { $0.config == config }
        if isChecking || !isSaved {
            results = []
            host = nil
        }
        // "Try again" would test what was typed before this link.
        if !isSaved { config = nil }
        let wasSample = store.isDemo
        isRedeeming = true
        probeTask = Task {
            defer { isRedeeming = false }
            do {
                let id: UUID
                var change: String?
                switch try await store.redeem(newConfig) {
                case .saved(let added): id = added
                case .updated(let known, let text): (id, change) = (known, text)
                }
                // The link is spent: from here on the step shows the saved client.
                if let saved = store.clients.first(where: { $0.id == id })?.config {
                    self.fromLink = true
                    check(saved, store: store, announce: true)
                }
                report(Self.note(change, sampleEnded: wasSample && !store.isDemo), store: store)
            } catch {
                report(error.localizedDescription, store: store)
                Haptics.play(.error)
            }
        }
    }

    /// Shows a result here, or as an alert once the Pair step is off screen.
    private func report(_ text: String?, store: UsageStore) {
        message = text
        if let text, isPastPairStep || !store.showOnboarding { store.pairingMessage = text }
    }

    private static func note(_ change: String?, sampleEnded: Bool) -> String? {
        let parts = [change, sampleEnded ? "The sample data is off now that a computer is paired." : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private func check(_ newConfig: CompanionConfig, store: UsageStore, announce: Bool) {
        config = newConfig
        localURL = newConfig.localURL ?? ""
        remoteURL = newConfig.remoteURL ?? ""
        token = newConfig.token
        message = nil
        host = nil
        probeTask?.cancel()
        results = newConfig.routes.map { RouteResult(route: $0, status: .checking) }
        probeTask = Task { await probe(newConfig, store: store, announce: announce) }
    }

    func retry(store: UsageStore) {
        guard let config else { return }
        adopt(config, store: store, fromLink: fromLink)
    }

    func connectManually(store: UsageStore) {
        adopt(CompanionConfig(localURL: localURL, remoteURL: remoteURL, token: token), store: store, fromLink: false)
    }

    func pasteLink(store: UsageStore) {
        guard let text = UIPasteboard.general.string, let pasted = CompanionConfig(pairingString: text) else {
            message = "The clipboard doesn't contain a Meterkat pairing link."
            return
        }
        adopt(pasted, store: store)
    }

    private func probe(_ config: CompanionConfig, store: UsageStore, announce: Bool) async {
        let test = await ConnectionTest.run(config) { route, result in
            guard !Task.isCancelled, let index = results.firstIndex(where: { $0.route == route }) else { return }
            withAnimation {
                switch result {
                case .success(let snapshot):
                    results[index].status = .connected
                    host = host ?? snapshot.host ?? "your computer"
                case .failure(let error):
                    results[index].status = .failed(Self.shortMessage(for: error))
                }
            }
        }
        guard !Task.isCancelled else { return }
        let wasSample = store.isDemo
        var change: String?
        if !store.clients.contains(where: { $0.config == config }) {
            switch await store.saveTested(config, fromLink: fromLink, test: test) {
            case .saved(_, let note):
                change = note
                report(Self.note(change, sampleEnded: wasSample && !store.isDemo), store: store)
            case .notSaved(let reason):
                report(reason, store: store)
                // It answered but isn't paired, so the step mustn't say it is.
                if test.reached {
                    results = []
                    host = nil
                }
                Haptics.play(.error)
                return
            }
        }
        // Fill the dashboard and widgets now rather than on the next tick. Even if
        // every route failed, this leaves an error on the dashboard, not a spinner.
        guard !Task.isCancelled else { return }
        if announce { Haptics.play(isConnected ? .success : .error) }
        let sampleWasOn = store.isDemo
        await store.refresh()
        // A computer saved earlier that answers now for the first time ends the sample too.
        if sampleWasOn, !store.isDemo, !Task.isCancelled { report(Self.note(change, sampleEnded: true), store: store) }
    }

    private static func shortMessage(for error: Error) -> String {
        if let error = error as? CompanionError {
            switch error {
            case .unauthorized: return "Token rejected"
            case .badURL: return "Invalid address"
            case .http(let code): return "HTTP \(code)"
            case .decoding: return "Unexpected response"
            default: return error.localizedDescription
            }
        }
        if let error = error as? URLError {
            switch error.code {
            case .timedOut: return "Timed out"
            case .cannotFindHost, .dnsLookupFailed: return "Host not found"
            case .cannotConnectToHost: return "Connection refused"
            case .notConnectedToInternet, .networkConnectionLost: return "No network"
            default: break
            }
        }
        return error.localizedDescription
    }
}

// MARK: - Steps

private struct WelcomeStep: View {
    var body: some View {
        StepScroll {
            GaugeMark()
                .frame(width: 144, height: 144)
                .frame(maxWidth: .infinity)
                .padding(.top, 8)

            VStack(spacing: 8) {
                Text("Meterkat")
                    .brandFont(.title)
                    .foregroundStyle(Brand.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("Your AI plan limits, one gauge for each window.")
                    .brandFont(.section)
                    .foregroundStyle(Brand.ink)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)

            Text("Meterkat tracks Claude, ChatGPT, Copilot, Gemini, Cursor and more, and forecasts when each limit will run out.")
                .brandFont(.body)
                .foregroundStyle(Brand.ink)

            StepSection("Where your data stays") {
                Text("Meterkat on your computer sends each provider sign-in only to its own provider to check usage. Meterkat on this iPhone only reads usage numbers from it, over your home network or Tailscale.")
            }
        }
    }
}

private struct CompanionStep: View {
    var body: some View {
        StepScroll {
            StepTitle("Set up your computer")

            Text("Your numbers come from Meterkat on your Mac or Linux machine. It reads the sign-ins already there for Claude Code, Codex, GitHub Copilot, Gemini CLI, Cursor and others. Meterkat on your computer sends each provider sign-in only to its own provider.")
                .brandFont(.body)
                .foregroundStyle(Brand.ink)

            StepSection("Get it") {
                GetCompanion("It's free. Open this page on your computer:")
            }

            StepSection("On a Mac") {
                Text("Install the Meterkat app from that page. Its menu bar icon shows your pairing QR code.")
            }

            StepSection("On Linux") {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Follow the Linux install notes on that page, then show the pairing code:")
                    CommandRow(command: "meterkat pair")
                }
            }
        }
    }
}

private struct PairStep: View {
    @EnvironmentObject private var store: UsageStore
    @ObservedObject var pairing: PairingModel
    @State private var showManual = false
    @FocusState private var field: Field?

    /// The fields for pairing by hand, in the order the keyboard's Next key follows.
    private enum Field { case local, remote, token }

    var body: some View {
        StepScroll {
            StepTitle("Pair with your computer")

            Text(pairing.isConnected
                 ? "Paired with \(pairing.host ?? "your computer")."
                 : "Scan the QR code from the Meterkat menu bar app or meterkat pair, then confirm it here. You can also paste the pairing link.")
                .brandFont(.body)
                .foregroundStyle(Brand.ink)

            if let message = pairing.message {
                Label(message, systemImage: "exclamationmark.triangle")
                    .brandFont(.body)
                    .foregroundStyle(Brand.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !pairing.results.isEmpty {
                results
            }

            VStack(alignment: .leading, spacing: 0) {
                Button("Paste pairing link") { pairing.pasteLink(store: store) }
                    .buttonStyle(PlainActionStyle())
                Button(showManual ? "Hide manual entry" : "Enter manually") {
                    withAnimation { showManual.toggle() }
                }
                .buttonStyle(PlainActionStyle())
            }

            if showManual { manualEntry }

            Text("Local network is used at home. Remote, such as Tailscale, works anywhere else. Both are optional, but at least one is needed.")
                .brandFont(.meta)
                .foregroundStyle(Brand.inkSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let host = pairing.host {
                HStack(spacing: 8) {
                    Circle().fill(Brand.amber).frame(width: 8, height: 8).accessibilityHidden(true)
                    Text("Connected to \(host)")
                        .brandFont(.label)
                        .foregroundStyle(Brand.ink)
                }
                .accessibilityElement(children: .combine)
            }
            ForEach(pairing.results) { result in
                RouteStatusRow(result: result)
            }
            if pairing.hasFailures, !pairing.isChecking {
                Button {
                    pairing.retry(store: store)
                } label: {
                    Label("Try again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(PlainActionStyle())
            }
        }
    }

    private var manualEntry: some View {
        VStack(spacing: 12) {
            InputField(title: "Local URL", placeholder: "http://192.168.1.20:47300", text: $pairing.localURL)
                .focused($field, equals: .local)
                .submitLabel(.next)
                .onSubmit { field = .remote }
            InputField(title: "Remote URL", placeholder: "http://100.x.y.z:47300", text: $pairing.remoteURL)
                .focused($field, equals: .remote)
                .submitLabel(.next)
                .onSubmit { field = .token }
            InputField(title: "Token", placeholder: "Pairing token", text: $pairing.token, secure: true)
                .focused($field, equals: .token)
                .submitLabel(.done)
            Button("Connect") { pairing.connectManually(store: store) }
                .buttonStyle(PlainActionStyle())
                .underline()
                .frame(maxWidth: .infinity, alignment: .leading)
                .disabled(!pairing.canConnectManually || pairing.isChecking)
        }
    }
}

private struct RouteStatusRow: View {
    var result: PairingModel.RouteResult

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(result.route.kind.label)
                    .brandFont(.label)
                    .foregroundStyle(Brand.ink)
                Spacer(minLength: 8)
                status
            }
            Text(result.route.baseURL)
                .brandFont(.meta)
                .foregroundStyle(Brand.inkSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var status: some View {
        switch result.status {
        case .checking:
            ProgressView()
        case .connected:
            Text("Reachable")
                .brandFont(.meta)
                .foregroundStyle(Brand.ink)
        case .failed(let reason):
            Label(reason, systemImage: "xmark.circle")
                .brandFont(.meta)
                .foregroundStyle(Brand.ink)
                .multilineTextAlignment(.trailing)
        }
    }
}

private struct NotificationsStep: View {
    var status: UNAuthorizationStatus

    var body: some View {
        StepScroll {
            StepTitle("Stay ahead of your limits")

            Text("Meterkat can tell you when it's worth getting back to work, and before you run out.")
                .brandFont(.body)
                .foregroundStyle(Brand.ink)

            StepSection("Reset alerts") {
                Text("A notification when a 5-hour, daily, weekly or monthly limit you've used refreshes.")
            }
            StepSection("Nearing-limit alerts") {
                Text("A heads-up when usage reaches a level you choose, like 80%.")
            }

            statusView
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var statusView: some View {
        switch status {
        case .authorized, .provisional, .ephemeral:
            Label("Notifications allowed", systemImage: "checkmark.circle")
                .brandFont(.label)
                .foregroundStyle(Brand.ink)
        case .denied:
            VStack(alignment: .leading, spacing: 4) {
                Label("Notifications are off for Meterkat", systemImage: "bell.slash")
                    .brandFont(.label)
                    .foregroundStyle(Brand.ink)
                Button("Open iOS Settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(PlainActionStyle())
                .underline()
            }
        default:
            EmptyView()
        }
    }
}

private struct ProvidersStep: View {
    @EnvironmentObject private var store: UsageStore

    var body: some View {
        // Full controls for what the computer is signed in to (or for everything
        // before the first fetch); the rest collapse into one short list.
        let signedIn = store.snapshot == nil
            ? ProviderID.allCases
            : ProviderID.allCases.filter { $0.isSignedIn(in: store.snapshot) }
        let others = ProviderID.allCases.filter { !signedIn.contains($0) }
        StepScroll {
            StepTitle("Providers and alerts")

            Text("Choose what to track and when to hear about it. You can change these any time in Settings.")
                .brandFont(.body)
                .foregroundStyle(Brand.ink)

            VStack(alignment: .leading, spacing: 24) {
                ForEach(signedIn) { provider in
                    ProviderAlertBlock(provider: provider)
                }
            }

            if !others.isEmpty {
                NotSignedInList(providers: others)
            }
        }
    }
}

/// Providers the paired computer isn't signed in to, one compact row each
/// with just the on/off switch. Their alerts are in Settings once they're on.
private struct NotSignedInList: View {
    @EnvironmentObject private var store: UsageStore
    var providers: [ProviderID]

    @ScaledMetric(relativeTo: .body) private var logoSize: CGFloat = 20

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Not signed in on your computer")
                .brandFont(.section)
                .foregroundStyle(Brand.ink)
                .accessibilityAddTraits(.isHeader)
            ForEach(providers) { provider in
                row(provider)
            }
            Text("Sign in on your computer and they'll report usage on the next refresh. Turn one on now to have it ready.")
                .brandFont(.meta)
                .foregroundStyle(Brand.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ provider: ProviderID) -> some View {
        Toggle(isOn: store.binding(provider, \.enabled).animation()) {
            HStack(spacing: 12) {
                ProviderLogo(providerID: provider.rawValue)
                    .frame(width: logoSize, height: logoSize)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(provider.displayName)
                        .brandFont(.label)
                        .foregroundStyle(Brand.ink)
                    if let detail = detail(provider) {
                        MetaText(detail)
                    }
                }
            }
        }
        .toggleStyle(BrandToggleStyle())
        .frame(minHeight: 44)
    }

    /// Only what the heading doesn't already say: a missing API key, or a
    /// companion too old to know the provider.
    private func detail(_ provider: ProviderID) -> String? {
        let summary = provider.statusSummary(in: store.snapshot)
        return summary == "Not signed in on your computer" ? nil : summary
    }
}

/// One provider's switch, limit alert and reset alerts on the Providers step.
private struct ProviderAlertBlock: View {
    @EnvironmentObject private var store: UsageStore
    var provider: ProviderID

    @ScaledMetric(relativeTo: .body) private var logoSize: CGFloat = 22

    private var settings: ProviderSettings { store.settings[provider] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: store.binding(provider, \.enabled).animation()) {
                HStack(spacing: 12) {
                    ProviderLogo(providerID: provider.rawValue)
                        .frame(width: logoSize, height: logoSize)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(provider.displayName)
                            .brandFont(.section)
                            .foregroundStyle(Brand.ink)
                        if store.snapshot != nil {
                            MetaText(provider.statusSummary(in: store.snapshot))
                        }
                    }
                }
            }
            .toggleStyle(BrandToggleStyle())
            .frame(minHeight: 44)

            if settings.enabled {
                Toggle(isOn: store.binding(provider, \.limitAlerts).animation()) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Nearing-limit alert").brandFont(.body).foregroundStyle(Brand.ink)
                        MetaText("Once per reset cycle, for each limit")
                    }
                }
                .toggleStyle(BrandToggleStyle())

                ThresholdSlider(value: settings.limitThreshold, mode: store.settings.barMode) { threshold in
                    store.updateSettings(for: provider) { $0.limitThreshold = threshold }
                }
                .disabled(!settings.limitAlerts)
                .opacity(settings.limitAlerts ? 1 : 0.4)

                VStack(alignment: .leading, spacing: 8) {
                    MetaText("Reset alerts")
                    HStack(spacing: 8) {
                        ForEach(provider.resetAlertOptions(in: store.snapshot)) { option in
                            SelectableChip(title: option.chip, isSelected: settings.announcesReset(of: option.windowID)) {
                                toggleReset(option.windowID)
                            }
                        }
                    }
                }
            }
        }
    }

    private func toggleReset(_ windowID: String) {
        let reset = store.resetBinding(provider, windowID)
        reset.wrappedValue = !reset.wrappedValue
    }
}

/// The first reading: one real window of the first provider with numbers, drawn
/// as every window will be on the Usage tab.
private struct ReadingStep: View {
    @EnvironmentObject private var store: UsageStore
    /// Pairing is confirmed or a client already exists.
    var connected: Bool

    var body: some View {
        StepScroll {
            StepTitle("Your first reading")
            if let reading {
                Text(store.isDemo
                     ? "This is a sample reading. The Usage tab shows more sample limits and their graphs."
                     : "This is a live reading from \(store.snapshot?.host ?? "your computer"). Every limit of every provider you turned on is on the Usage tab, each with its own graph.")
                    .brandFont(.body)
                    .foregroundStyle(Brand.ink)
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 8) {
                            ProviderLogo(providerID: reading.provider.id)
                                .frame(width: 18, height: 18)
                                .accessibilityHidden(true)
                            Text(reading.provider.name)
                                .brandFont(.section)
                                .foregroundStyle(Brand.ink)
                        }
                        let series = store.history?.series(provider: reading.provider.identityKey, window: reading.window.id)
                        UsageChartView(window: reading.window, providerID: reading.provider.id,
                                       mode: store.settings.barMode, samples: series?.samples ?? [],
                                       now: context.date, predictionData: series?.prediction,
                                       isCompact: true, compactChartHeight: 140, showsHeader: true,
                                       providerName: reading.provider.name,
                                       updatedAt: reading.provider.fetchedAt ?? store.snapshot?.generatedAt,
                                       inspectable: false)
                        UsageGraphLegend()
                    }
                }
            } else if connected {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Waiting for the first reading from your computer…")
                        .brandFont(.body)
                        .foregroundStyle(Brand.inkSecondary)
                }
            } else {
                Text("Nothing to read yet. Pair a computer in Settings, under Clients, when you're ready, or try the sample data from the Usage tab.")
                    .brandFont(.body)
                    .foregroundStyle(Brand.ink)
            }
        }
    }

    /// The first enabled provider with a window to draw, and that window.
    private var reading: (provider: ProviderUsage, window: UsageWindow)? {
        for provider in store.visibleProviders where provider.isOK {
            if let window = provider.windows.first { return (provider, window) }
        }
        return nil
    }
}

// MARK: - Building blocks

/// Scrollable, left-aligned column shared by every step.
private struct StepScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                content
            }
            .frame(maxWidth: DuoColumn.width, alignment: .leading)
            .fittingBesideFold(maxWidth: DuoColumn.width)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
    }
}

private struct StepTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .brandFont(.title)
            .foregroundStyle(Brand.ink)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A `section` heading over body text, grouped by whitespace alone.
private struct StepSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .brandFont(.section)
                .foregroundStyle(Brand.ink)
                .accessibilityAddTraits(.isHeader)
            content
                .brandFont(.body)
                .foregroundStyle(Brand.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A shell command in monospace with a plain Copy action. No box around it.
private struct CommandRow: View {
    var command: String
    @State private var copied = false

    var body: some View {
        HStack(spacing: 12) {
            Text(verbatim: command)
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(Brand.ink)
                .textSelection(.enabled)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            Button {
                UIPasteboard.general.string = command
                withAnimation { copied = true }
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    withAnimation { copied = false }
                }
            } label: {
                Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(PlainActionStyle())
        }
        .frame(minHeight: 44)
    }
}

private struct InputField: View {
    var title: String
    var placeholder: String
    @Binding var text: String
    var secure = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            BrandFieldLabel(title)
            Group {
                if secure {
                    SecureField(placeholder, text: $text)
                } else {
                    TextField(placeholder, text: $text)
                        .keyboardType(.URL)
                }
            }
            .textFieldStyle(BrandFieldStyle())
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        }
    }
}

private struct SelectableChip: View {
    var title: String
    var isSelected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .brandFont(.label)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(isSelected ? Brand.ground : Brand.ink)
                .background(isSelected ? Brand.ink : Brand.surface,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.15), value: isSelected)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
