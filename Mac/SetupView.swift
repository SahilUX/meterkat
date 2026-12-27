import AppKit
import SwiftUI

/// First-run setup in the main window: install the companion, choose the
/// providers to track, and optionally pair a phone. Back sits top left,
/// the one primary action is pinned bottom-trailing (the Mac's place for it),
/// and Set Up Later or Skip is plain text beside it.
struct SetupView: View {
    enum Step: Int, CaseIterable {
        case welcome
        case companion
        case providers
        case iPhone
    }

    @EnvironmentObject private var model: CompanionModel
    @AppStorage(Prefs.setupDone) private var setupDone = false
    @StateObject private var installer: CompanionInstaller
    @State private var step: Step
    /// For `--render-setup`, which can't run the steps' async loading.
    private let previewProviders: [DetectedProvider]?

    init(step: Step = .welcome, preview: (providers: [DetectedProvider], phase: CompanionInstaller.Phase)? = nil) {
        _step = State(initialValue: step)
        _installer = StateObject(wrappedValue: CompanionInstaller(phase: preview?.phase ?? .checking,
                                                                  isPreview: preview != nil))
        previewProviders = preview?.providers
    }

    private let column: CGFloat = 560

    var body: some View {
        VStack(spacing: 0) {
            if previewProviders != nil {
                // An offscreen render draws nothing inside a ScrollView.
                page
                Spacer(minLength: 0)
            } else {
                ScrollView { page }
                    .softScrollEdges()
            }
            footer
        }
        .background(Brand.ground)
        .brandContext(.macWindow)
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 24) {
            if step != .welcome {
                Button { move(-1) } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .keyButtonStyle(PlainActionStyle())
                .keyboardShortcut("[", modifiers: .command)
            } else {
                AppIconMark()
            }
            content
        }
        .frame(maxWidth: column, alignment: .leading)
        .padding(.horizontal, 32)
        .padding(.top, 40)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case .welcome:
            title("Welcome to Meterkat",
                  "See how much of your Claude, ChatGPT, Copilot and other plan limits you've used: here, in the menu bar and on your phone.")
            Text("A small background service, the companion, uses the sign-ins already on this Mac to check each provider's usage. The companion sends each sign-in only to its own provider. Meterkat reads the usage numbers.")
                .brandFont(.body)
                .foregroundStyle(Brand.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        case .companion:
            title("Install the companion", "It runs in the background and starts when you log in.")
            CompanionInstallStep(installer: installer)
        case .providers:
            title("Choose providers",
                  "Turn off the ones you don't use. The companion stops checking them, and they disappear everywhere, your phone included.")
            ProviderSetupList(presetFromDetection: true, providers: previewProviders ?? [])
        case .iPhone:
            title("Pair your phone", "Optional. You can do this later in Settings > Connection.")
            PairingSection(showsTitle: false)
        }
    }

    private func title(_ text: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text)
                .brandFont(.title)
                .foregroundStyle(Brand.ink)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .brandFont(.body)
                .foregroundStyle(Brand.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footer: some View {
        HStack(spacing: 24) {
            Spacer()
            if step == .companion, !companionReady {
                Button("Set Up Later") { finish() }
                    .keyButtonStyle(PlainActionStyle())
                    .help("Use Meterkat without the companion for now")
            } else if step == .iPhone {
                Button("Skip for Now") { finish() }
                    .keyButtonStyle(PlainActionStyle())
            }
            primary
                .keyButtonStyle(InkButtonStyle(large: true), ring: 26)
                .keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: column)
        .padding(.horizontal, 32)
        .padding(.top, 12)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity)
    }

    /// The one primary action: Continue, or the companion step's own action
    /// until it's running.
    @ViewBuilder
    private var primary: some View {
        switch step {
        case .iPhone:
            Button("Done") { finish() }
        case .companion where !companionReady:
            switch installer.phase {
            case .ready:
                Button(Launchd.isInstalled ? "Update Companion" : "Install Companion") {
                    Task { await installer.install(model: model) }
                }
            case .failed:
                Button("Try Again") { Task { await installer.install(model: model) } }
            case .needsPython:
                Button("Check Again") { Task { await installer.check(model: model) } }
            case .checking, .installing:
                Button("Continue") {}.disabled(true)
            }
        default:
            Button("Continue") { move(1) }
        }
    }

    private var companionReady: Bool { installer.isCurrent(model) }

    private func move(_ offset: Int) {
        step = Step(rawValue: step.rawValue + offset) ?? step
    }

    private func finish() {
        setupDone = true
        Task { await model.refresh(force: true) }
    }
}

/// The app icon at the top of the welcome page.
private struct AppIconMark: View {
    var body: some View {
        Image(nsImage: NSApp.applicationIconImage ?? NSImage())
            .resizable()
            .interpolation(.high)
            .frame(width: 72, height: 72)
            // The icon art sits inside a transparent margin (100 of 1024 px
            // on Apple's grid); pull it out so the tile lines up with the title.
            .padding(.leading, -72 * 100 / 1024)
            .accessibilityHidden(true)
    }
}

/// Finds Python, then installs or updates the companion service.
@MainActor
final class CompanionInstaller: ObservableObject {
    enum Phase: Equatable {
        case checking
        case needsPython
        case ready
        case installing
        case failed(String)
    }

    @Published var phase: Phase
    let isPreview: Bool

    init(phase: Phase = .checking, isPreview: Bool = false) {
        self.phase = phase
        self.isPreview = isPreview
    }

    func isCurrent(_ model: CompanionModel) -> Bool {
        Launchd.isInstalled && model.state == .online && !CompanionCLI.isOutdated(model.snapshot?.companionVersion)
    }

    func check(model: CompanionModel) async {
        guard !isPreview else { return }
        phase = .checking
        await model.refresh()
        guard !isCurrent(model) else { return }
        phase = await CompanionCLI.findPython() == nil ? .needsPython : .ready
    }

    func install(model: CompanionModel) async {
        phase = .installing
        do {
            try await CompanionCLI.install()
            // The service needs a moment to start listening.
            for _ in 0..<10 {
                try? await Task.sleep(for: .seconds(1))
                await model.refresh()
                if isCurrent(model) { break }
            }
            phase = isCurrent(model) ? .ready : .failed("The companion was installed but isn't answering yet. Check the log:\n\(Launchd.log)")
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}

/// What the companion step shows; its actions are the setup footer's primary button.
struct CompanionInstallStep: View {
    @EnvironmentObject private var model: CompanionModel
    @ObservedObject var installer: CompanionInstaller

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if installer.isCurrent(model) {
                status("Companion \(model.snapshot?.companionVersion ?? "") is running.", symbol: "checkmark.circle")
            } else {
                switch installer.phase {
                case .checking:
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Checking this Mac…").brandFont(.body).foregroundStyle(Brand.inkSecondary)
                    }
                case .needsPython:
                    Text("The companion needs Python 3, which comes with Apple's Command Line Tools. Install them, then check again.")
                        .brandFont(.body)
                        .foregroundStyle(Brand.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Install Command Line Tools") { CompanionCLI.installDeveloperTools() }
                        .keyButtonStyle(PlainActionStyle())
                case .ready:
                    Text(Launchd.isInstalled
                         ? "This Mac has companion \(model.snapshot?.companionVersion ?? "(unknown version)"). Meterkat comes with \(CompanionCLI.bundledVersion ?? "a newer one")."
                         : "It goes in ~/.local/share/meterkat, with the meterkat command in ~/.local/bin.")
                        .brandFont(.body)
                        .foregroundStyle(Brand.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                case .installing:
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Installing…").brandFont(.body).foregroundStyle(Brand.inkSecondary)
                    }
                case .failed(let log):
                    status("Installing the companion failed.", symbol: "exclamationmark.triangle")
                    ScrollView {
                        Text(log)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(Brand.ink)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 160)
                }
            }
        }
        .task { await installer.check(model: model) }
    }

    private func status(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .brandFont(.label)
            .foregroundStyle(Brand.ink)
    }
}

/// The providers the companion can track, what was found for each, and the
/// changes made to them (switch, key). Shared by the first-run list and the
/// Settings Providers pages, so both run the same CompanionCLI calls.
@MainActor
final class ProviderSetupModel: ObservableObject {
    @Published var providers: [DetectedProvider]
    @Published var isLoading = true
    @Published var error: String?
    @Published var keyDrafts: [String: String] = [:]
    @Published var busy: Set<String> = []
    /// Set by the view that owns the model, for the usage refresh after a change.
    weak var app: CompanionModel?
    /// Made-up providers for `--render-settings --demo`; nil in the app.
    static var renderProviders: [DetectedProvider]?

    init(providers: [DetectedProvider] = []) {
        self.providers = providers
    }

    func enabled(_ provider: DetectedProvider) -> Binding<Bool> {
        Binding(
            get: { provider.enabled },
            set: { [weak self] on in
                // Shown at once. `change` reads the real state back.
                if let index = self?.providers.firstIndex(where: { $0.id == provider.id }) { self?.providers[index].enabled = on }
                self?.change(provider) { try await CompanionCLI.setEnabled(on, provider: provider.id) }
            }
        )
    }

    func draft(_ provider: DetectedProvider) -> Binding<String> {
        Binding(get: { self.keyDrafts[provider.id] ?? "" }, set: { self.keyDrafts[provider.id] = $0 })
    }

    func save(_ key: String, for provider: DetectedProvider) {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        change(provider) { [weak self] in
            try await CompanionCLI.saveKey(key, provider: provider.id)
            self?.keyDrafts[provider.id] = nil
            // A key is only saved to be used.
            if !provider.enabled { try await CompanionCLI.setEnabled(true, provider: provider.id) }
        }
    }

    func removeKey(for provider: DetectedProvider) {
        change(provider) { try await CompanionCLI.deleteKey(provider: provider.id) }
    }

    /// Runs a config change, then re-reads detection and the companion's usage.
    func change(_ provider: DetectedProvider, _ action: @escaping () async throws -> Void) {
        busy.insert(provider.id)
        Task {
            do {
                try await action()
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
            await load()
            busy.remove(provider.id)
            await app?.refresh(force: true)
        }
    }

    /// `preset`: when every provider is still on (nothing chosen yet), turn
    /// off the ones without credentials.
    func load(preset: Bool = false) async {
        isLoading = true
        defer { isLoading = false }
        do {
            var detected = try await CompanionCLI.detect()
            if preset, detected.allSatisfy(\.enabled) {
                for provider in detected where !provider.found {
                    try await CompanionCLI.setEnabled(false, provider: provider.id)
                }
                detected = try await CompanionCLI.detect()
                await app?.refresh(force: true)
            }
            providers = detected
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// The key field with Save, for the providers that take a key. On a
/// provider's page Save is that page's one filled action; in setup's list it
/// is plain text (the step's Continue is the filled one). Removing a saved key
/// is the provider page's red button, not here.
struct ProviderKeyField: View {
    @ObservedObject var setup: ProviderSetupModel
    let provider: DetectedProvider
    var prominentSave = false

    var body: some View {
        let draft = setup.draft(provider)
        return VStack(alignment: .leading, spacing: 6) {
            BrandFieldLabel(provider.id == "copilot" ? "GitHub token" : "API key")
            HStack {
                SecureField(provider.savedKey ? "Replace the saved key" : (provider.id == "copilot" ? "GitHub token" : "API key"),
                            text: draft)
                    .textFieldStyle(BrandFieldStyle())
                    .tint(Brand.ink)
                    .frame(maxWidth: 260)
                    .onSubmit { setup.save(draft.wrappedValue, for: provider) }
                saveButton(draft)
                    .disabled(draft.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .controlSize(.small)
    }
}

extension ProviderKeyField {
    @ViewBuilder
    fileprivate func saveButton(_ draft: Binding<String>) -> some View {
        let save = { setup.save(draft.wrappedValue, for: provider) }
        if prominentSave {
            Button("Save Key", action: save).keyButtonStyle(InkButtonStyle(), ring: 26)
        } else {
            Button("Save", action: save).keyButtonStyle(PlainActionStyle())
        }
    }
}

/// Each provider with what was found on this Mac, a switch to track it, and
/// a key field for the providers that take one. Changes apply at once.
struct ProviderSetupList: View {
    @EnvironmentObject private var model: CompanionModel
    /// First run: providers without credentials start off.
    var presetFromDetection = false
    @StateObject private var setup: ProviderSetupModel

    init(presetFromDetection: Bool = false, providers: [DetectedProvider] = []) {
        self.presetFromDetection = presetFromDetection
        _setup = StateObject(wrappedValue: ProviderSetupModel(providers: providers))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if setup.isLoading && setup.providers.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Looking for sign-ins…").brandFont(.body).foregroundStyle(Brand.inkSecondary)
                }
                .padding(.vertical, 8)
            }
            ForEach(setup.providers) { provider in
                row(provider)
            }
            if let error = setup.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .brandFont(.body)
                    .foregroundStyle(Brand.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
            Button {
                Task { await setup.load() }
            } label: {
                Label("Check Again", systemImage: "arrow.clockwise")
            }
            .keyButtonStyle(PlainActionStyle())
            .disabled(setup.isLoading)
            .padding(.top, 12)
        }
        .task {
            setup.app = model
            await setup.load(preset: presetFromDetection)
        }
    }

    private func row(_ provider: DetectedProvider) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ProviderLogo(providerID: provider.id)
                .frame(width: 18, height: 18)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(provider.name)
                    .brandFont(.label)
                    .foregroundStyle(Brand.ink)
                if provider.found {
                    Label(provider.source ?? "Found", systemImage: "checkmark.circle")
                        .brandFont(.meta)
                        .foregroundStyle(Brand.inkSecondary)
                } else if let hint = provider.hint {
                    Text(verbatim: hint.replacingOccurrences(of: "`", with: ""))
                        .brandFont(.meta)
                        .foregroundStyle(Brand.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if provider.takesKey && (!provider.found || provider.savedKey) {
                    ProviderKeyField(setup: setup, provider: provider)
                }
            }
            Spacer(minLength: 12)
            if setup.busy.contains(provider.id) {
                ProgressView().controlSize(.small)
            }
            Toggle("Track \(provider.name)", isOn: setup.enabled(provider))
                .labelsHidden()
                .toggleStyle(.brandSwitch)
                .controlSize(.small)
                .disabled(setup.busy.contains(provider.id))
        }
        .padding(.vertical, 10)
    }
}
