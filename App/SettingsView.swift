import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications

/// Screens pushed from the Settings root.
enum SettingsPage: Hashable {
    case clients
    case client(UUID)
    case addClient
    case devices(UUID)
    case display
    case widgets
    case about
    case provider(ProviderID)
}

/// Settings root, in the spec's order: Connection, Providers and alerts,
/// Appearance, Platform, Help and About.
struct SettingsView: View {
    /// Parts of the root list that can be scrolled to on appear.
    enum Anchor: Hashable {
        case providers
    }

    @EnvironmentObject private var store: UsageStore

    @Environment(\.scenePhase) private var scenePhase
    @State private var path: [SettingsPage]
    @State private var pendingAnchor: Anchor?
    @State private var exportingSkill = false
    @State private var skillExportError: String?
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined

    /// `initialPath` opens sub-pages right away, e.g. for the debug screen router.
    init(initialPath: [SettingsPage] = [], scrollTo anchor: Anchor? = nil) {
        _path = State(initialValue: initialPath)
        _pendingAnchor = State(initialValue: anchor)
    }

    /// A pairing or client edit that holds unsaved input or a route check still running.
    /// Looks at the whole stack: the Devices page opens from a client page, and popping
    /// it away would drop that client page's state too.
    private var isEditingClient: Bool {
        path.contains { page in
            switch page {
            case .addClient, .client: return true
            case .clients, .devices, .display, .widgets, .about, .provider: return false
            }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { proxy in
                List {
                    header
                    connectionSection
                    providersSection
                    appearanceSection
                    platformSection
                    helpSection
                }
                .brandList()
                .toolbar(.hidden, for: .navigationBar)
                .task {
                    await refreshNotificationStatus()
                }
                .task {
                    // Once, after the first layout pass.
                    guard let anchor = pendingAnchor else { return }
                    pendingAnchor = nil
                    try? await Task.sleep(for: .milliseconds(100))
                    switch anchor {
                    case .providers:
                        let first = ProviderID.signedInFirst(in: store.snapshot).first ?? .claude
                        proxy.scrollTo(first, anchor: .top)
                    }
                }
            }
            .navigationTitle("Settings")
            // Settings opens on its home page after another tab or the background, and when
            // its tab is tapped again. Deliberate exception: on the Add client and client
            // pages the typed name, addresses, token, pairing code and route checks live in
            // view-local state, and people leave the app mid-pairing to copy a token or scan
            // a code. Those pages, and anything pushed from them, stay put until the user leaves them, or taps the tab again.
            .onChange(of: store.selectedTab) { _, tab in
                if tab != .settings, !isEditingClient { path = [] }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background, !isEditingClient { path = [] }
                // Picks up a change made in iOS Settings.
                if phase == .active { Task { await refreshNotificationStatus() } }
            }
            .onChange(of: store.settingsHomeRequests) {
                path = []
            }
            .navigationDestination(for: SettingsPage.self) { page in
                switch page {
                case .clients: ClientsView()
                case .client(let id): CompanionSettingsView(clientID: id)
                case .addClient: CompanionSettingsView()
                case .devices(let id): DevicesView(clientID: id)
                case .display: DisplaySettingsView()
                case .widgets: WidgetGuideView()
                case .about:
                    AboutView()
                        .navigationTitle("About")
                        .navigationBarTitleDisplayMode(.inline)
                case .provider(let provider): ProviderSettingsView(provider: provider)
                }
            }
            .fileExporter(isPresented: $exportingSkill, document: SkillDocument(),
                          contentType: UTType(filenameExtension: "md") ?? .plainText,
                          defaultFilename: "SKILL.md") { result in
                if case .failure(let error) = result { skillExportError = error.localizedDescription }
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
    }

    // MARK: Header

    /// The screen's title with the small amber gauge.
    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Text("Settings")
                .brandFont(.title)
                .foregroundStyle(Brand.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            AmberGaugeTile(size: 40)
        }
        .listRowSeparator(.hidden)
        .brandRows()
    }

    // MARK: Connection

    private var connectionSection: some View {
        BrandSection("Connection") {
            if store.isDemo {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Sample data")
                        .brandFont(.label)
                    MetaText("Meterkat is showing made-up usage so you can look around. Nothing here comes from a real account, and exiting leaves nothing behind.")
                    Button("Exit sample data", role: .destructive) { store.endDemo() }
                        .buttonStyle(PlainActionStyle())
                }
            }
            NavigationLink(value: SettingsPage.clients) {
                SettingsRowLabel(title: "Clients", subtitle: clientsSummary)
            }
            NavigationLink(value: SettingsPage.addClient) {
                SettingsRowLabel(title: "Pair a computer", subtitle: "Scan a QR code or paste a pairing link")
            }
        } footer: {
            Text("Each client is a computer running the companion. The default client supplies a provider that more than one client reports. Devices that can read a computer's usage are under its client.")
        }
    }

    private var clientsSummary: String {
        let count = store.clients.count
        return count == 0 ? "No clients paired" : "\(count) paired · \(store.clients.first?.name ?? "Default") is default"
    }

    // MARK: Providers

    private var providersSection: some View {
        BrandSection("Providers and alerts", footer: "Turn providers on or off and choose their alerts.") {
            ForEach(ProviderID.signedInFirst(in: store.snapshot)) { provider in
                NavigationLink(value: SettingsPage.provider(provider)) {
                    providerRow(provider)
                }
                .id(provider)
            }
        }
    }

    private func providerRow(_ provider: ProviderID) -> some View {
        let untested = store.snapshot?.provider(provider)?.isUntested == true
        let summary = provider.statusSummary(in: store.snapshot)
        return SettingsRowLabel(
            title: provider.displayName,
            subtitle: untested ? "\(summary) · Untested" : summary,
            trailing: store.settings[provider].enabled ? nil : "Off"
        ) {
            ProviderLogo(providerID: provider.rawValue)
                .foregroundStyle(Brand.ink)
        }
    }

    // MARK: Appearance

    private var appearanceSection: some View {
        BrandSection("Appearance") {
            NavigationLink(value: SettingsPage.display) {
                SettingsRowLabel(title: "Show usage as", subtitle: store.settings.barMode.label)
            }
            NavigationLink(value: SettingsPage.widgets) {
                SettingsRowLabel(title: "Widgets", subtitle: "Add Meterkat to the Home Screen or Lock Screen")
            }
        }
    }

    // MARK: Platform

    /// Only what this iPhone supports: whether alerts may notify.
    private var platformSection: some View {
        BrandSection("Platform", footer: notificationFooter) {
            switch notificationStatus {
            case .notDetermined:
                Button("Allow notifications") {
                    Task {
                        await NotificationManager.requestAuthorization()
                        await refreshNotificationStatus()
                    }
                }
            case .denied:
                Button("Open notification settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            default:
                SettingsValueRow("Notifications") { Text("Allowed") }
            }
        }
    }

    private var notificationFooter: String {
        switch notificationStatus {
        case .notDetermined: return "Reset and nearing-limit alerts need permission to notify you."
        case .denied: return "Notifications are off for Meterkat, so alerts can't reach you. Turn them on in iOS Settings."
        default: return "Choose which alerts each provider sends under Providers and alerts."
        }
    }

    private func refreshNotificationStatus() async {
        notificationStatus = await NotificationManager.authorizationStatus()
    }

    // MARK: Help and About

    private var helpSection: some View {
        BrandSection("Help and About") {
            Button("Setup guide") { store.showOnboarding = true }
            if store.canStartDemo {
                Button("Try with sample data") { store.startDemo() }
            }
            VStack(alignment: .leading, spacing: 4) {
                Button("Save Meterkat skill") { exportingSkill = true }
                MetaText("Save SKILL.md to Downloads in Files, then add it to your AI tool on the computer running the companion.")
            }
            Link("Privacy policy", destination: URL(string: "https://sahilsaleem.com/apps/meterkat/privacy")!)
            Link("Send feedback", destination: URL(string: "mailto:support@sahilsaleem.com?subject=Meterkat%20feedback")!)
            NavigationLink(value: SettingsPage.about) {
                Text("About Meterkat")
            }
        }
    }
}

// MARK: - Rows

/// A title, a one-line summary and an optional icon for a navigation row. The
/// icon scales with Dynamic Type; the text wraps instead of truncating at large sizes.
struct SettingsRowLabel<Icon: View>: View {
    var title: String
    var subtitle: String
    var trailing: String?
    @ViewBuilder var icon: Icon

    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 20

    init(title: String, subtitle: String, trailing: String? = nil, @ViewBuilder icon: () -> Icon) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
        self.icon = icon()
    }

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                // Large text: the icon goes above the words, so they get the row's
                // whole width and never break mid-word.
                VStack(alignment: .leading, spacing: 6) {
                    iconView
                    texts
                    if let trailing { trailingText(trailing) }
                }
            } else {
                HStack(spacing: 12) {
                    iconView
                    texts
                    Spacer(minLength: 8)
                    if let trailing { trailingText(trailing) }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private extension SettingsRowLabel {
    @ViewBuilder var iconView: some View {
        if Icon.self != EmptyView.self {
            icon
                .frame(width: min(iconSize, 32), height: min(iconSize, 32))
                .accessibilityHidden(true)
        }
    }

    var texts: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .brandFont(.label)
                .foregroundStyle(Brand.ink)
            Text(subtitle)
                .brandFont(.meta)
                .foregroundStyle(Brand.inkSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    func trailingText(_ text: String) -> some View {
        Text(text)
            .brandFont(.meta)
            .foregroundStyle(Brand.inkSecondary)
    }
}

extension SettingsRowLabel where Icon == EmptyView {
    init(title: String, subtitle: String, trailing: String? = nil) {
        self.init(title: title, subtitle: subtitle, trailing: trailing) { EmptyView() }
    }
}

/// A title with a value on the trailing edge, e.g. "Using  (wifi) Local
/// network". At accessibility text sizes the value moves under the title so
/// neither side gets squeezed. Use this rather than `LabeledContent` around a
/// `Label`, which can lay out hundreds of points tall at those sizes.
struct SettingsValueRow<Value: View>: View {
    var title: String
    @ViewBuilder var value: Value

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(_ title: String, @ViewBuilder value: () -> Value) {
        self.title = title
        self.value = value()
    }

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        layout {
            Text(title)
                .fixedSize(horizontal: false, vertical: true)
            if !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: 8)
            }
            value
                .foregroundStyle(Brand.inkSecondary)
                .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
