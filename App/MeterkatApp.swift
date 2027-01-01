import SwiftUI
import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        WatchSync.shared.activate()
        // Both must happen before launch finishes.
        NotificationManager.installDelegate()
        BackgroundRefresh.register()
        return true
    }
}

@main
struct MeterkatApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = UsageStore()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        Brand.registerFonts()
        PhoneChrome.configure()
        DesignMigration.migrateSharedStore()
        #if DEBUG
        // Before `store` is created, so the onboarding cover never shows.
        DebugLaunch.prepare()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .onOpenURL { url in
                    store.handleOpenURL(url)
                }
                .onContinueUserActivity(HandoffTarget.activityType) { store.continueHandoff($0) }
                .task {
                    // First run asks for permission on the onboarding Notifications
                    // step instead. Afterwards this is a no-op once decided.
                    if asksForNotifications {
                        await NotificationManager.requestAuthorization()
                    }
                    BackgroundRefresh.schedule()
                }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active:
                Task { await NotificationManager.clearDeliveredAlerts() }
                store.startAutoRefresh()
            case .background:
                store.stopAutoRefresh()
                BackgroundRefresh.schedule()
            default:
                break
            }
        }
    }

    private var asksForNotifications: Bool {
        #if DEBUG
        // Visual QA runs shouldn't stop at the permission prompt.
        if DebugLaunch.screen != nil { return false }
        #endif
        return SharedStore.hasCompletedOnboarding
    }
}

struct RootView: View {
    @EnvironmentObject private var store: UsageStore

    var body: some View {
        TabView(selection: Binding(
            get: { store.selectedTab },
            set: { tab in
                // Tapping the selected Settings tab again returns to its home page.
                if tab == store.selectedTab, tab == .settings { store.requestSettingsHome() }
                store.selectedTab = tab
            }
        )) {
            DashboardView()
                .toolbarBackground(Brand.ground, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
                .tabItem { Label("Usage", systemImage: "gauge.with.dots.needle.33percent") }
                .tag(AppTab.dashboard)
            settings
                .toolbarBackground(Brand.ground, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
        // Native navigation uses Meterkat's accent.
        .tint(Brand.amber)
        .brandContext(.phone)
        #if DEBUG
        .modifier(DebugScreenRouter())
        #endif
        .alert(
            "Pairing",
            isPresented: Binding(
                // During onboarding the Pair step shows the result instead.
                get: { store.pairingMessage != nil && !store.showOnboarding },
                set: { if !$0 { store.pairingMessage = nil } }
            ),
            actions: { Button("OK", role: .cancel) {} },
            message: { Text(store.pairingMessage ?? "") }
        )
        .confirmsPairingAddition(store, isEnabled: !store.showOnboarding)
        .fullScreenCover(isPresented: $store.showOnboarding) {
            OnboardingView()
                .environmentObject(store)
        }
    }
}

extension View {
    /// A link opened from another app must not add a client silently.
    func confirmsPairingAddition(_ store: UsageStore, isEnabled: Bool = true) -> some View {
        alert(
            "Add client?",
            isPresented: Binding(
                get: { isEnabled && store.pendingPairing != nil },
                set: { if !$0 { store.pendingPairing = nil } }
            ),
            presenting: store.pendingPairing,
            actions: { config in
                Button("Add client") { store.acceptPairing(config) }
                Button("Cancel", role: .cancel) {}
            },
            message: { config in
                Text("Pair with \(config.addressList)?")
            }
        )
        .alert(
            "Replace saved computer?",
            isPresented: Binding(
                get: { isEnabled && store.replacementQuestion != nil },
                set: { isPresented in
                    // One turn later, so a button's own answer counts whichever SwiftUI runs first.
                    guard !isPresented, let id = store.replacementQuestion?.id else { return }
                    Task { store.answerReplacement(id, false) }
                }
            ),
            presenting: store.replacementQuestion
        ) { question in
            Button("Replace \(question.name)", role: .destructive) { store.answerReplacement(question.id, true) }
            Button("Cancel", role: .cancel) { store.answerReplacement(question.id, false) }
        } message: { question in
            Text("Replace the saved connection for \(question.name) with \(question.addresses)? Continue only if this pairing comes from \(question.name).")
        }
    }
}

extension RootView {
    private var settings: SettingsView {
        #if DEBUG
        return SettingsView(initialPath: DebugLaunch.settingsPath)
        #else
        return SettingsView()
        #endif
    }
}

#if DEBUG
/// Launch arguments for visual QA, e.g.
/// `-MeterkatDebugScreen settings.companion -MeterkatSkipOnboarding YES`.
/// Read once from the argument domain of `UserDefaults.standard`.
enum DebugLaunch {
    /// dashboard, settings, settings.companion, settings.display,
    /// settings.providers, settings.providers.add (the plus list open), settings.provider.<id>,
    /// settings.account.<id> (its account number `MeterkatDebugAccountIndex`, from 0), settings.alerts, settings.alerts.<id>,
    /// settings.client, settings.client.rename (its rename sheet open), settings.client.connection
    /// (its addresses page), settings.devices, settings.owner (the Get owner access sheet,
    /// for a viewer client), settings.widgets, settings.about,
    /// onboarding, onboarding.<step>, widgets.
    /// `-MeterkatDebugPairLinkFile PATH` opens the pairing link stored in that file;
    /// `-MeterkatDebugConfirmPairing YES` accepts the "Add client?" question for it.
    static let screen = UserDefaults.standard.string(forKey: "MeterkatDebugScreen")
    static let skipsOnboarding = UserDefaults.standard.bool(forKey: "MeterkatSkipOnboarding")
    static let usageStyle = UserDefaults.standard.string(forKey: "MeterkatDebugUsageStyle").flatMap(UsageStyle.init(rawValue:))
    static let barMode = UserDefaults.standard.string(forKey: "MeterkatDebugBarMode").flatMap(BarMode.init(rawValue:))

    @MainActor private static var didApply = false

    /// Runs before the store exists.
    static func prepare() {
        if skipsOnboarding { SharedStore.hasCompletedOnboarding = true }
        // `-MeterkatDebugAccounts YES` saves a made-up reading with several Claude accounts, one hidden and
        // one with its own alerts.
        if UserDefaults.standard.bool(forKey: "MeterkatDebugAccounts") { saveSampleAccounts() }
        // `-MeterkatDebugSampleClientsURL http://host:port` saves two made-up clients
        // (Studio Mac, and Home server on the next port) for screenshots of the Clients pages.
        // `-MeterkatDebugSampleOwner YES` also makes this iPhone an owner of Studio Mac, for the
        // Devices page (the companion at that address has to answer /v1/devices).
        if let base = UserDefaults.standard.string(forKey: "MeterkatDebugSampleClientsURL"),
           let url = URL(string: base), let port = url.port, let host = url.host {
            let owner = UserDefaults.standard.bool(forKey: "MeterkatDebugSampleOwner")
            let studio = PairedClient(name: "Studio Mac", config: CompanionConfig(localURL: base, remoteURL: nil, token: "sample-token"),
                                      ownerDeviceID: owner ? "sample-owner" : nil, usageDeviceID: owner ? "d2" : nil)
            if owner { OwnerKeychain.set("sample-owner-token", for: studio.id) }
            SharedStore.clients = [
                studio,
                PairedClient(name: "Home server", config: CompanionConfig(localURL: "http://\(host):\(port + 1)", remoteURL: nil, token: "sample-token")),
            ]
        }
    }

    private static func saveSampleAccounts() {
        func usage(_ id: ProviderID, _ account: String, _ percent: Double, plan: String, status: String = "ok") -> ProviderUsage {
            ProviderUsage(id: id.rawValue, name: id.displayName, plan: plan, account: account, status: status, fetchedAt: .now,
                          windows: status != "ok" ? [] : [
                              UsageWindow(id: "five_hour", kind: "session", label: "5-hour", percent: percent,
                                          resetsAt: .now + 5_100, windowSeconds: 18_000),
                              UsageWindow(id: "weekly", kind: "weekly", label: "Weekly", percent: percent / 2,
                                          resetsAt: .now + 250_000, windowSeconds: 604_800)
                          ])
        }
        let providers = [usage(.claude, "sam@example.com", 42, plan: "Ultra"), usage(.claude, "second.account@example.com", 88, plan: "Max"),
                         usage(.claude, "~/.claude-work", 0, plan: "Max", status: "error"), usage(.claude, "old.login@example.com", 3, plan: "Pro"),
                         usage(.openai, "sam@example.com", 35, plan: "Plus")]
        var studio = PairedClient(name: "Studio Mac", config: CompanionConfig(localURL: "http://127.0.0.1:9", remoteURL: nil, token: "sample-token"))
        studio.snapshot = UsageSnapshot(generatedAt: .now, providers: providers)
        SharedStore.clients = [studio]
        SharedStore.lastSnapshot = studio.snapshot
        var settings = UsageSettings()
        settings[.claude].limitAlerts = true
        settings.setAlerts(settings[.claude], for: providers[1])
        settings.setShown(false, providers[3])
        SharedStore.usageSettings = settings
    }

    static var tab: AppTab? {
        guard let screen else { return nil }
        if screen == "dashboard" { return .dashboard }
        if screen == "settings" || screen.hasPrefix("settings.") { return .settings }
        return nil
    }

    static var settingsPath: [SettingsPage] {
        switch screen {
        case "settings.companion", "settings.clients": return [.clients]
        case "settings.addClient": return [.clients, .addClient]
        case "settings.client", "settings.client.rename", "settings.owner":
            return SharedStore.clients.first.map { [.clients, .client($0.id)] } ?? [.clients]
        case "settings.client.connection":
            return SharedStore.clients.first.map { [.clients, .client($0.id), .clientConnection($0.id)] } ?? [.clients]
        case "settings.devices": return SharedStore.clients.first.map { [.clients, .client($0.id), .devices($0.id)] } ?? [.clients]
        case "settings.display": return [.display]
        case "settings.widgets": return [.widgets]
        case "settings.about": return [.about]
        case "settings.providers", "settings.providers.add": return [.providers]
        case "settings.alerts": return [.alerts]
        default:
            if let provider = provider(after: "settings.provider.") { return [.providers, .provider(provider)] }
            if let provider = provider(after: "settings.account."),
               let account = SharedStore.usageSettings.accounts(of: provider, in: SharedStore.lastSnapshot)
                .dropFirst(UserDefaults.standard.integer(forKey: "MeterkatDebugAccountIndex")).first {
                return [.providers, .provider(provider), .account(provider, account.identityKey)]
            }
            if let provider = provider(after: "settings.alerts.") { return [.alerts, .providerAlerts(provider)] }
            return []
        }
    }

    /// The provider named after `prefix` in the screen name, e.g. `claude` in `settings.alerts.claude`.
    private static func provider(after prefix: String) -> ProviderID? {
        guard let screen, screen.hasPrefix(prefix) else { return nil }
        return ProviderID(rawValue: String(screen.dropFirst(prefix.count)))
    }

    /// Selects the tab, forces the onboarding cover and applies display
    /// overrides. Once per launch.
    @MainActor
    static func apply(to store: UsageStore) {
        guard !didApply else { return }
        didApply = true
        if let tab { store.selectedTab = tab }
        if screen == "onboarding" || screen?.hasPrefix("onboarding.") == true { store.showOnboarding = true }
        // The system asks before opening a meterkat:// link in the simulator, and nothing can tap it.
        if let file = UserDefaults.standard.string(forKey: "MeterkatDebugPairLinkFile"),
           let link = try? String(contentsOfFile: file, encoding: .utf8),
           let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)) {
            store.handleOpenURL(url)
            // Skips the "Add client?" alert that nothing can tap.
            if UserDefaults.standard.bool(forKey: "MeterkatDebugConfirmPairing"), let pending = store.pendingPairing {
                store.acceptPairing(pending)
            }
        }
        if usageStyle != nil || barMode != nil {
            var settings = store.settings
            if let usageStyle { settings.usageStyle = usageStyle }
            if let barMode { settings.barMode = barMode }
            store.updateSettings(settings)
        }
    }
}

/// Applies `DebugLaunch` to the root view and presents the widget gallery.
private struct DebugScreenRouter: ViewModifier {
    @EnvironmentObject private var store: UsageStore
    @State private var showWidgetGallery = DebugLaunch.screen == "widgets"

    func body(content: Content) -> some View {
        content
            .onAppear { DebugLaunch.apply(to: store) }
            .fullScreenCover(isPresented: $showWidgetGallery) {
                WidgetGalleryView()
                    .environmentObject(store)
            }
    }
}
#endif
