import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The sections of Settings, in the order `docs/design-system.md` sets.
enum SettingsTab: String, CaseIterable, Identifiable {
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

/// The Settings window (⌘,): one toolbar tab per section.
struct SettingsView: View {
    @AppStorage("settingsTab") private var tab = SettingsTab.connection

    var body: some View {
        TabView(selection: $tab) {
            ForEach(SettingsTab.allCases) { item in
                ScrollView {
                    item.pane
                        .settingsPane()
                }
                .background(Brand.ground)
                .tabItem { Label(item.tabTitle, systemImage: item.symbol) }
                .tag(item)
            }
        }
        .frame(width: 560, height: 600)
        .brandContext(.macWindow)
    }
}

/// Settings inside the main window: the same sections, picked with a
/// segmented control at the top.
struct SettingsPage: View {
    @AppStorage("settingsTab") private var tab = SettingsTab.connection

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("Settings")
                    .brandFont(.title)
                    .foregroundStyle(Brand.ink)
                    .accessibilityAddTraits(.isHeader)
                Picker("Section", selection: $tab) {
                    ForEach(SettingsTab.allCases) { Text($0.tabTitle).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                tab.pane
            }
            .padding(.horizontal, 32)
            .padding(.top, 24)
            .padding(.bottom, 40)
            .frame(maxWidth: 640, alignment: .leading)
        }
        .brandContext(.macWindow)
    }
}

// MARK: - Layout

extension View {
    /// Margins for a pane in the Settings window.
    func settingsPane() -> some View {
        padding(24).frame(maxWidth: .infinity, alignment: .leading)
    }
}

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
                .toggleStyle(.switch)
                .controlSize(.small)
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
    @State private var isUpdating = false
    @State private var updateError: String?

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
                    let outdated = CompanionCLI.isOutdated(version)
                    SettingsRow(title: "Version",
                                detail: outdated ? CompanionCLI.bundledVersion.map { "Meterkat comes with \($0)." } : nil) {
                        HStack(spacing: 12) {
                            Text(version).brandFont(.body).foregroundStyle(Brand.ink).monospacedDigit()
                            if outdated, let bundled = CompanionCLI.bundledVersion {
                                Button(isUpdating ? "Updating…" : "Update to \(bundled)") { update() }
                                    .disabled(isUpdating)
                            }
                        }
                    }
                }
                SettingsRow(title: "Log", detail: "What the companion did, for troubleshooting.") {
                    Button("Open Log") { NSWorkspace.shared.open(URL(fileURLWithPath: Launchd.log)) }
                }
            }
            SettingsGroup(title: "iPhone",
                          intro: "Scan the code with the Meterkat app on your iPhone. It then reads usage from this Mac at home and away.") {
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
        .alert("Couldn't update the companion", isPresented: Binding(
            get: { updateError != nil },
            set: { if !$0 { updateError = nil } }
        )) {
            Button("OK", role: .cancel) { updateError = nil }
        } message: {
            Text(updateError ?? "")
        }
    }

    /// Reinstalls the companion from the copy in this app.
    private func update() {
        isUpdating = true
        Task {
            do {
                try await CompanionCLI.install()
                try? await Task.sleep(for: .seconds(2))
                await model.refresh(force: true)
            } catch {
                updateError = error.localizedDescription
            }
            isUpdating = false
        }
    }
}

// MARK: - Providers

/// Which providers the companion tracks, and their keys.
struct ProvidersSettings: View {
    var body: some View {
        SettingsGroup(title: "Providers",
                      intro: "Providers you turn off aren't checked, and they disappear here, in the menu bar and on your iPhone.") {
            ProviderSetupList()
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
                    Picker("Show", selection: $barMode) {
                        ForEach(BarMode.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                SettingsRow(title: "Theme") {
                    Picker("Theme", selection: $theme) {
                        ForEach(AppTheme.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }
            SettingsGroup(title: "Menu bar",
                          footer: showInDock ? nil : "Show in Dock is off, so the menu bar item stays on to keep Meterkat reachable.") {
                // One of the two stays on, or the app couldn't be reached.
                SettingsToggle(title: "Show in menu bar", isOn: $showInMenuBar)
                    .disabled(!showInDock)
                Group {
                    SettingsRow(title: "Readouts", detail: "One item for every provider, or one item each.") {
                        Picker("Readouts", selection: $iconStyle) {
                            ForEach(IconStyle.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                    SettingsToggle(title: "Provider logos", isOn: $showLogos)
                    SettingsToggle(title: "Provider colours", detail: "Off draws the readouts in the menu bar's own colour.",
                                   isOn: $colored)
                }
                .disabled(!showInMenuBar)
            }
            SettingsGroup(title: "Providers in the menu bar") {
                ForEach(providerChoices, id: \.id) { choice in
                    SettingsRow(title: choice.name, detail: choice.hasLimits ? nil : "No limits to show right now.") {
                        Toggle("Show \(choice.name)", isOn: shown(choice.id))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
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
            // UPDATES: UpdatesSettingsSection()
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
    @Environment(\.openWindow) private var openWindow
    @State private var skillExportError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            SettingsGroup(title: "Help") {
                SettingsRow(title: "Setup guide", detail: "Install or update the companion and choose providers again.") {
                    Button("Run Setup Again…") {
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

// MARK: - iPhone pairing

/// The pairing QR code and addresses for the iPhone app.
struct PairingSection: View {
    @EnvironmentObject private var model: CompanionModel
    @State private var copied: String?
    /// Off where the surrounding view already names it.
    var showsTitle = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsTitle {
                Text("Pair iPhone")
                    .brandFont(.section)
                    .foregroundStyle(Brand.ink)
            }
            if let pairing = model.pairing {
                HStack(alignment: .top, spacing: 16) {
                    if let qr = model.qrCode {
                        // A white quiet zone in both modes, so cameras can read it.
                        Image(nsImage: qr)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 148, height: 148)
                            .padding(8)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .accessibilityLabel("Pairing code")
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Scan with the Meterkat app or the iPhone Camera. The code expires after 5 minutes.")
                            .brandFont(.meta)
                            .foregroundStyle(Brand.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button { copy(pairing.link, key: "link") } label: {
                            Label(copied == "link" ? "Copied" : "Copy pairing link",
                                  systemImage: copied == "link" ? "checkmark" : "link")
                        }
                        .buttonStyle(PlainActionStyle())
                        Button { Task { await model.refresh(includePairing: true, force: true) } } label: {
                            Label("New code", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(PlainActionStyle())
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    urlRow("Local", pairing.local)
                    urlRow("Remote", pairing.remote)
                }
            } else {
                Text(model.pairingIssue ?? (model.state == .online ? "Loading…" : "Available once the companion is running."))
                    .brandFont(.body)
                    .foregroundStyle(Brand.inkSecondary)
            }
        }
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
