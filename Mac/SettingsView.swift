import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The sections of Settings, in the order `docs/design-system.md` sets.
enum SettingsTab: String, CaseIterable, Identifiable {
    /// The defaults key for the section Settings shows.
    static let storageKey = "settingsTab"

    case connection
    case providers
    case appearance
    case platform
    case help

    var id: String { rawValue }

    var title: String {
        switch self {
        case .connection: return "Connection"
        case .providers: return "Providers"
        case .appearance: return "Appearance"
        case .platform: return "Platform"
        case .help: return "Help and About"
        }
    }

    /// The toolbar tab's shorter name.
    var tabTitle: String { self == .help ? "Help" : title }

    var symbol: String {
        switch self {
        case .connection: return "bolt.horizontal"
        case .providers: return "square.stack.3d.up"
        case .appearance: return "paintbrush"
        case .platform: return "macwindow"
        case .help: return "questionmark.circle"
        }
    }

    @ViewBuilder
    var pane: some View {
        switch self {
        case .connection: ConnectionSettings()
        case .providers: ProvidersSettings()
        case .appearance: AppearanceSettings()
        case .platform: PlatformSettings()
        case .help: HelpSettings()
        }
    }
}

/// The sections of Settings as a row of brand tabs.
struct SettingsTabBar: View {
    @Binding var tab: SettingsTab

    var body: some View {
        BrandNav(items: SettingsTab.allCases.map { BrandNavItem(value: $0, title: $0.tabTitle, symbol: $0.symbol) },
                 selection: $tab, axis: .horizontal, label: "Settings sections")
    }
}

/// Settings inside the main window: the same sections, picked with the
/// brand tab bar. The window header shows the title.
struct SettingsPage: View {
    @AppStorage(SettingsTab.storageKey) private var tab = SettingsTab.connection

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 28 + the bar's own 4 pt of focus-ring room lines the tabs up
            // with the 32 pt content column.
            SettingsTabBar(tab: $tab)
                .padding(.horizontal, 28)
                .padding(.top, 4)
                .padding(.bottom, 4)
            ScrollView {
                tab.pane
                    .padding(.horizontal, 32)
                    .padding(.top, 16)
                    .padding(.bottom, 40)
                    // A readable column: the window's width up to 720, so
                    // rows keep their values on the right at any window size.
                    .frame(maxWidth: 720, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .brandContext(.macWindow)
    }
}

// MARK: - Layout

/// A group of settings: a `section` heading, its rows, and an optional
/// note. No box: whitespace groups it.
struct SettingsGroup<Content: View>: View {
    let title: String
    /// What the group is for, under its heading.
    var intro: String?
    /// A note that depends on the settings, under the rows.
    var footer: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .brandFont(.section)
                    .foregroundStyle(Brand.ink)
                    .accessibilityAddTraits(.isHeader)
                if let intro {
                    Text(intro)
                        .brandFont(.body)
                        .foregroundStyle(Brand.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 12) { content }
            if let footer {
                Text(footer)
                    .brandFont(.meta)
                    .foregroundStyle(Brand.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A row: its name (and a line of detail) on the left, its control on the right.
struct SettingsRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .brandFont(.label)
                    .foregroundStyle(Brand.ink)
                if let detail {
                    Text(detail)
                        .brandFont(.meta)
                        .foregroundStyle(Brand.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 16)
            control
        }
        .frame(minHeight: 24)
    }
}

/// A switch whose row names it, so the label isn't drawn twice.
struct SettingsToggle: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    var body: some View {
        SettingsRow(title: title, detail: detail) {
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.brandSwitch)
        }
    }
}

/// Underlined ink text that opens a link.
struct InkLink: View {
    let title: String
    let url: URL

    var body: some View {
        Link(destination: url) {
            Text(title)
                .underline()
                .brandFont(.label)
                .foregroundStyle(Brand.ink)
        }
        .buttonStyle(.plain)
        .help(url.absoluteString)
    }
}

// MARK: - Connection

struct ConnectionSettings: View {
    @EnvironmentObject private var model: CompanionModel
    @Environment(\.openWindow) private var openWindow
    @AppStorage(Prefs.mainSection) private var section = MainSection.usage

    var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            SettingsGroup(title: "Companion",
                          intro: "The companion runs in the background on this Mac, reads your provider sign-ins and serves the usage numbers.") {
                SettingsRow(title: "Status") { ConnectionStatus() }
                StatusBanner()
                if let host = model.host {
                    SettingsRow(title: "Computer") {
                        Text(host).brandFont(.body).foregroundStyle(Brand.ink).textSelection(.enabled)
                    }
                }
                if let version = model.snapshot?.companionVersion {
                    // Updating is in Platform > Updates, with the app.
                    SettingsRow(title: "Version") {
                        Text(version).brandFont(.body).foregroundStyle(Brand.ink).monospacedDigit()
                    }
                }
                SettingsRow(title: "Log", detail: "What the companion did, for troubleshooting.") {
                    Button("Open Log") { NSWorkspace.shared.open(URL(fileURLWithPath: Launchd.log)) }
                }
            }
            SettingsGroup(title: "Phone",
                          intro: "Scan the code with the Meterkat app on your phone. It then reads usage from this Mac at home and away.") {
                PairingSection(showsTitle: false)
            }
            SettingsGroup(title: "Other machines",
                          intro: "Servers and other computers running the companion, and the devices paired with each.") {
                SettingsRow(title: "Machines") {
                    Button("Manage Machines…") {
                        section = .machines
                        AppDelegate.present { openWindow(id: MainWindow.id) }
                    }
                }
            }
        }
    }
}

// MARK: - Providers

/// Which providers the companion tracks, and their keys: a compact list, and
/// one provider's page pushed in place of it. The pushed page is plain state,
/// so switching Settings tab or leaving Settings returns to the list.
struct ProvidersSettings: View {
    @EnvironmentObject private var model: CompanionModel
    @StateObject private var setup = ProviderSetupModel(providers: ProviderSetupModel.renderProviders ?? [])
    /// `--render-settings --provider <id>` opens a page for the renderer.
    @State private var openID: String? = UserDefaults.standard.string(forKey: "settingsProvider")

    var body: some View {
        Group {
            if let openID {
                ProviderPage(setup: setup, providerID: openID) { self.openID = nil }
            } else {
                SettingsGroup(title: "Providers",
                              intro: "Providers you turn off aren't checked, and they disappear here, in the menu bar and on your phone.") {
                    ProviderCompactList(setup: setup) { openID = $0 }
                }
            }
        }
        .task {
            setup.app = model
            // `--render-settings --demo` shows made-up providers and runs nothing.
            guard ProviderSetupModel.renderProviders == nil else {
                setup.isLoading = false
                return
            }
            await setup.load()
        }
    }
}

/// One row per provider: the row opens its page, the switch tracks it.
private struct ProviderCompactList: View {
    @ObservedObject var setup: ProviderSetupModel
    let open: (String) -> Void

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
        }
    }

    private func row(_ provider: DetectedProvider) -> some View {
        let status = ProviderStatus.line(provider)
        return HStack(spacing: 12) {
            Button { open(provider.id) } label: {
                HStack(spacing: 12) {
                    ProviderLogo(providerID: provider.id)
                        .frame(width: 18, height: 18)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(provider.name)
                            .brandFont(.label)
                            .foregroundStyle(Brand.ink)
                        Text(verbatim: status)
                            .brandFont(.meta)
                            .foregroundStyle(Brand.inkSecondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(provider.name), \(status)")
            .accessibilityHint("Opens \(provider.name) settings")
            if setup.busy.contains(provider.id) {
                ProgressView().controlSize(.small)
            }
            Toggle("Track \(provider.name)", isOn: setup.enabled(provider))
                .labelsHidden()
                .toggleStyle(.brandSwitch)
                .controlSize(.small)
                .disabled(setup.busy.contains(provider.id))
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Brand.inkSecondary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 10)
    }
}

enum ProviderStatus {
    /// The one meta line for a provider's row.
    static func line(_ provider: DetectedProvider) -> String {
        var parts: [String] = []
        if provider.found {
            parts.append(provider.source.map { "Found in \($0)" } ?? "Found")
        } else if provider.savedKey {
            parts.append("Key saved")
        } else if let hint = provider.hint {
            let plain = hint.replacingOccurrences(of: "`", with: "")
            // Cut at the first ". " or line break, not at the dot in "Z.ai".
            let end = plain.range(of: #"\.(\s|$)|\n"#, options: .regularExpression)
            let first = end.map { String(plain[..<$0.lowerBound]) } ?? plain
            parts.append(first.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            parts.append("Not found")
        }
        return parts.joined(separator: " · ")
    }
}

/// One provider's page: back, the logo and name (the hero), what was found
/// (muted), the switch, the key field with its filled Save, Check Again as
/// plain text, and Remove Key alone at the bottom in red.
private struct ProviderPage: View {
    @ObservedObject var setup: ProviderSetupModel
    let providerID: String
    let back: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Button(action: back) {
                Label("Providers", systemImage: "chevron.left")
            }
            .buttonStyle(PlainActionStyle())
            .keyboardShortcut("[", modifiers: .command)
            .accessibilityLabel("Back to Providers")
            // Escape goes back too, without taking layout space.
            .background {
                Button("Back", action: back)
                    .keyboardShortcut(.cancelAction)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
            if let provider = setup.providers.first(where: { $0.id == providerID }) {
                content(provider)
            } else if setup.isLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Looking for sign-ins…").brandFont(.body).foregroundStyle(Brand.inkSecondary)
                }
            } else {
                Text("This provider isn't available.").brandFont(.body).foregroundStyle(Brand.inkSecondary)
                if let error = setup.error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .brandFont(.body)
                        .foregroundStyle(Brand.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func content(_ provider: DetectedProvider) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                ProviderLogo(providerID: provider.id)
                    .frame(width: 26, height: 26)
                    .accessibilityHidden(true)
                Text(provider.name)
                    .brandFont(.title)
                    .foregroundStyle(Brand.ink)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 4) {
                if provider.found {
                    Label(provider.source.map { "Found in \($0)" } ?? "Found", systemImage: "checkmark.circle")
                        .brandFont(.body)
                        .foregroundStyle(Brand.inkSecondary)
                } else if let hint = provider.hint {
                    Text(verbatim: hint.replacingOccurrences(of: "`", with: ""))
                        .brandFont(.body)
                        .foregroundStyle(Brand.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            SettingsRow(title: "Track \(provider.name)",
                        detail: "Off stops checking it, and it disappears here, in the menu bar and on your phone.") {
                HStack(spacing: 8) {
                    if setup.busy.contains(provider.id) {
                        ProgressView().controlSize(.small)
                    }
                    Toggle("Track \(provider.name)", isOn: setup.enabled(provider))
                        .labelsHidden()
                        .toggleStyle(.brandSwitch)
                        .disabled(setup.busy.contains(provider.id))
                }
            }
            if provider.takesKey {
                VStack(alignment: .leading, spacing: 8) {
                    Text(provider.id == "copilot" ? "GitHub token" : "API key")
                        .brandFont(.label)
                        .foregroundStyle(Brand.ink)
                    ProviderKeyField(setup: setup, provider: provider, prominentSave: true)
                }
            }
            if let error = setup.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .brandFont(.body)
                    .foregroundStyle(Brand.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                Task { await setup.load() }
            } label: {
                Label("Check Again", systemImage: "arrow.clockwise")
            }
            .buttonStyle(PlainActionStyle())
            .disabled(setup.isLoading)
            if provider.takesKey && provider.savedKey {
                DestructiveAction(
                    title: "Remove Key",
                    confirmTitle: "Remove the saved \(provider.name) key?",
                    message: "Meterkat stops checking \(provider.name) with it until you save a key again.",
                    fullWidth: false
                ) {
                    setup.removeKey(for: provider)
                }
                .disabled(setup.busy.contains(provider.id))
                .padding(.top, 16)
            }
        }
    }
}

// MARK: - Appearance

struct AppearanceSettings: View {
    @EnvironmentObject private var model: CompanionModel
    @AppStorage(Prefs.barMode) private var barMode = BarMode.used
    @AppStorage(Prefs.theme) private var theme = AppTheme.system
    @AppStorage(Prefs.showInMenuBar) private var showInMenuBar = true
    @AppStorage(Prefs.showInDock) private var showInDock = true
    @AppStorage(Prefs.iconStyle) private var iconStyle = IconStyle.combined
    @AppStorage(Prefs.showLogos) private var showLogos = true
    @AppStorage(Prefs.colored) private var colored = false
    @AppStorage(Prefs.hiddenProviders) private var hiddenProviders = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            SettingsGroup(title: "Usage") {
                SettingsRow(title: "Show", detail: "Every graph, number and forecast follows this, here and in the menu bar.") {
                    BrandSegmented(label: "Show", options: BarMode.allCases.map { ($0, $0.label) }, selection: $barMode)
                }
                SettingsRow(title: "Theme") {
                    BrandSegmented(label: "Theme", options: AppTheme.allCases.map { ($0, $0.label) }, selection: $theme)
                }
            }
            SettingsGroup(title: "Menu bar",
                          footer: showInDock ? nil : "Show in Dock is off, so the menu bar item stays on to keep Meterkat reachable.") {
                // One of the two stays on, or the app couldn't be reached.
                SettingsToggle(title: "Show in menu bar", isOn: $showInMenuBar)
                    .disabled(!showInDock)
                Group {
                    SettingsRow(title: "Readouts", detail: "One item for every provider, or one item each.") {
                        BrandSegmented(label: "Readouts", options: IconStyle.allCases.map { ($0, $0.label) }, selection: $iconStyle)
                    }
                    SettingsToggle(title: "Provider logos", isOn: $showLogos)
                    SettingsToggle(title: "Provider colours", detail: "Off draws the readouts in the menu bar's own colour. Keep logos on: black and white providers look alike without them.",
                                   isOn: $colored)
                }
                .disabled(!showInMenuBar)
            }
            SettingsGroup(title: "Providers in the menu bar") {
                ForEach(providerChoices, id: \.id) { choice in
                    SettingsRow(title: choice.name, detail: choice.hasLimits ? nil : "No limits to show right now.") {
                        Toggle("Show \(choice.name)", isOn: shown(choice.id))
                            .labelsHidden()
                            .toggleStyle(.brandSwitch)
                    }
                    .disabled(!choice.hasLimits || !showInMenuBar)
                }
            }
        }
    }

    /// Providers the companion reports, or the known ones before the first fetch.
    private var providerChoices: [(id: String, name: String, hasLimits: Bool)] {
        let providers = model.providers
        guard !providers.isEmpty else {
            return ProviderID.allCases.map { ($0.rawValue, $0.displayName, true) }
        }
        var seen = Set<String>()
        return providers.compactMap { provider in
            guard seen.insert(provider.id).inserted else { return nil }
            return (provider.id, provider.name, !provider.menuBarWindows.isEmpty)
        }
    }

    private func shown(_ id: String) -> Binding<Bool> {
        Binding(
            get: { !Prefs.ids(hiddenProviders).contains(id) },
            set: { shown in
                var hidden = Prefs.ids(hiddenProviders)
                if shown { hidden.remove(id) } else { hidden.insert(id) }
                hiddenProviders = Prefs.raw(hidden)
            }
        )
    }
}

// MARK: - Platform

struct PlatformSettings: View {
    @AppStorage(Prefs.showInMenuBar) private var showInMenuBar = true
    @AppStorage(Prefs.showInDock) private var showInDock = true
    @State private var startAtLogin = Launchd.LoginItem.isEnabled
    @State private var loginItemError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            UpdatesSettingsSection()
            SettingsGroup(title: "This Mac",
                          footer: "With Show in Dock off, the Dock icon appears only while a Meterkat window is open. The menu bar item stays on so you can always reach Meterkat.") {
                SettingsToggle(title: "Start at login", detail: "Opens in the menu bar when you log in.", isOn: Binding(
                    get: { startAtLogin },
                    set: { setStartAtLogin($0) }
                ))
                // One of the two stays on, or the app couldn't be reached.
                SettingsToggle(title: "Show in Dock", isOn: $showInDock)
                    .disabled(!showInMenuBar)
            }
        }
        .alert("Couldn't change the login item", isPresented: Binding(
            get: { loginItemError != nil },
            set: { if !$0 { loginItemError = nil } }
        )) {
            Button("OK", role: .cancel) { loginItemError = nil }
        } message: {
            Text(loginItemError ?? "")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // `meterkat install` and `meterkat uninstall` also change it.
            startAtLogin = Launchd.LoginItem.isEnabled
        }
    }

    /// Registers or removes Meterkat as a login item.
    private func setStartAtLogin(_ on: Bool) {
        do {
            try Launchd.LoginItem.setEnabled(on)
        } catch {
            loginItemError = error.localizedDescription
        }
        startAtLogin = Launchd.LoginItem.isEnabled
    }
}

// MARK: - Help and About

struct HelpSettings: View {
    private static let privacy = URL(string: "https://sahilsaleem.com/apps/meterkat/privacy")!
    private static let feedback = URL(string: "mailto:support@sahilsaleem.com?subject=Meterkat%20feedback")!

    @AppStorage(Prefs.setupDone) private var setupDone = false
    @AppStorage(Prefs.mainSection) private var section = MainSection.usage
    @Environment(\.openWindow) private var openWindow
    @State private var skillExportError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            SettingsGroup(title: "Help") {
                SettingsRow(title: "Setup guide", detail: "Install or update the companion and choose providers again.") {
                    Button("Run Setup Again…") {
                        section = .usage
                        setupDone = false
                        AppDelegate.present { openWindow(id: MainWindow.id) }
                    }
                }
                SettingsRow(title: "Meterkat skill",
                            detail: "Save SKILL.md and add it to your AI tool. It reads your limits through the local meterkat command.") {
                    Button("Save Skill…") { saveSkill() }
                }
            }
            SettingsGroup(title: "About") {
                SettingsRow(title: "Meterkat", detail: AboutView.versionText) {
                    Button("About Meterkat") {
                        AppDelegate.present { openWindow(id: AboutWindow.id) }
                    }
                }
                InkLink(title: "Privacy policy", url: Self.privacy)
                InkLink(title: "Send feedback", url: Self.feedback)
            }
        }
        .alert("Couldn't save the skill", isPresented: Binding(
            get: { skillExportError != nil },
            set: { if !$0 { skillExportError = nil } }
        )) {
            Button("OK", role: .cancel) { skillExportError = nil }
        } message: {
            Text(skillExportError ?? "")
        }
    }

    private func saveSkill() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        panel.nameFieldStringValue = "SKILL.md"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try SkillFile.data().write(to: url, options: .atomic)
            } catch {
                skillExportError = error.localizedDescription
            }
        }
    }
}

// MARK: - Phone pairing

/// Observes only the window containing this section, including popovers.
private struct PairingWindowObserver: NSViewRepresentable {
    var onAttach: () -> Void
    var onClose: () -> Void

    func makeNSView(context: Context) -> WindowView {
        let view = WindowView()
        view.onAttach = onAttach
        view.onClose = onClose
        return view
    }

    func updateNSView(_ view: WindowView, context: Context) {
        view.onAttach = onAttach
        view.onClose = onClose
    }

    final class WindowView: NSView {
        var onAttach: () -> Void = {}
        var onClose: () -> Void = {}

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: nil)
            NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
            guard let window else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(windowClosing),
                                                   name: NSWindow.willCloseNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(windowBecameKey),
                                                   name: NSWindow.didBecomeKeyNotification, object: window)
            onAttach()
        }

        @objc private func windowClosing() { onClose() }
        @objc private func windowBecameKey() { onAttach() }
        deinit { NotificationCenter.default.removeObserver(self) }
    }
}

/// The pairing QR code and addresses for the phone app.
struct PairingSection: View {
    @EnvironmentObject private var model: CompanionModel
    @State private var copied: String?
    @State private var pairing: PairingInfo?
    @State private var qrCode: NSImage?
    @State private var pairingIssue: String?
    @State private var isLive = false
    @State private var renewalTask: Task<Void, Never>?
    @State private var generation = 0
    @State private var exhausted = false
    @State private var updateRequired = false
    @State private var sectionVisible = false
    @State private var windowOpen = false
    /// Off where the surrounding view already names it.
    var showsTitle = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsTitle {
                Text("Pair a phone")
                    .brandFont(.section)
                    .foregroundStyle(Brand.ink)
            }
            if let pairing {
                HStack(alignment: .top, spacing: 16) {
                    if qrCode != nil || (exhausted && !updateRequired) {
                        ZStack {
                            // A white quiet zone in both modes, so cameras can read it.
                            if let qr = qrCode {
                                Image(nsImage: qr)
                                .interpolation(.none)
                                .resizable()
                                .frame(width: 148, height: 148)
                                .padding(8)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .blur(radius: isLive ? 0 : 8)
                                .accessibilityLabel("Pairing code")
                                .accessibilityHidden(!isLive)
                            }
                            if exhausted && !updateRequired {
                                Button("Code expired. Generate new code") { restart() }
                                    .buttonStyle(.borderedProminent)
                                    .tint(Brand.amber)
                                    .frame(width: 142)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Scan with the Meterkat app, or the iPhone Camera. The code expires after 5 minutes.")
                            .brandFont(.meta)
                            .foregroundStyle(Brand.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button { copy(pairing.link, key: "link") } label: {
                            Label(copied == "link" ? "Copied" : "Copy pairing link",
                                  systemImage: copied == "link" ? "checkmark" : "link")
                        }
                        .buttonStyle(PlainActionStyle())
                        .disabled(!isLive)
                        Button { restart() } label: {
                            Label(updateRequired ? "Try again" : "New code", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(PlainActionStyle())
                    }
                }
                if let pairingIssue {
                    Text(pairingIssue)
                        .brandFont(.meta)
                        .foregroundStyle(Brand.inkSecondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    urlRow("Local", pairing.local)
                    urlRow("Remote", pairing.remote)
                }
            } else {
                Text(pairingIssue ?? (model.state == .online ? "Loading…" : "Available once the companion is running."))
                    .brandFont(.body)
                    .foregroundStyle(Brand.inkSecondary)
                if exhausted {
                    Button(updateRequired ? "Try again" : "Generate new code") { restart() }
                }
            }
        }
        .background(PairingWindowObserver(onAttach: windowAttached, onClose: windowClosed))
        .onAppear {
            sectionVisible = true
            start()
        }
        .onDisappear {
            sectionVisible = false
            stop()
        }
        .onChange(of: model.state) { _, state in
            switch state {
            case .online: start()
            case .offline, .notInstalled: stop()
            case .connecting, .failed:
                if pairing == nil { stop() }
            }
        }
    }

    @MainActor private func windowAttached() {
        windowOpen = true
        start()
    }

    @MainActor private func windowClosed() {
        windowOpen = false
        stop()
    }

    @MainActor private func restart() {
        stop()
        start()
    }

    @MainActor private func start() {
        guard sectionVisible, windowOpen, model.state == .online, renewalTask == nil else { return }
        generation += 1
        let current = generation
        let clock = ContinuousClock()
        exhausted = false
        updateRequired = false
        pairingIssue = nil
        renewalTask = Task { @MainActor in
            let lifecycle = PairingCodeLifecycle<PairingInfo>(
                fetch: { await model.freshPairing() },
                now: { clock.now },
                sleep: { try await clock.sleep(until: $0) },
                publish: { event in
                    guard generation == current else { return }
                    switch event {
                    case .received(let info):
                        pairing = info
                        qrCode = QRCode.image(for: info.link)
                        pairingIssue = nil
                        exhausted = false
                        isLive = true
                    case .expired(let stopped):
                        isLive = false
                        exhausted = stopped
                    case .failed(let error, let stopped):
                        isLive = false
                        pairingIssue = error.message
                        updateRequired = error == .updateRequired
                        exhausted = stopped
                    }
                }
            )
            await lifecycle.run()
            // Keep renewalTask non-nil so becoming key cannot restart a stopped session.
        }
    }

    @MainActor private func stop() {
        generation += 1
        renewalTask?.cancel()
        renewalTask = nil
        isLive = false
        exhausted = false
        updateRequired = false
        pairing = nil
        qrCode = nil
        pairingIssue = nil
        copied = nil
    }

    private func urlRow(_ title: String, _ url: String?) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .brandFont(.meta)
                .foregroundStyle(Brand.inkSecondary)
                .frame(width: 48, alignment: .leading)
            Text(url ?? "Not available")
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(url == nil ? Brand.inkSecondary : Brand.ink)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: 0)
            if let url {
                Button { copy(url, key: title) } label: {
                    Image(systemName: copied == title ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(PlainActionStyle())
                .help("Copy the \(title.lowercased()) address")
                .accessibilityLabel("Copy the \(title.lowercased()) address")
            }
        }
    }

    private func copy(_ text: String, key: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = key
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if copied == key { copied = nil }
        }
    }
}
