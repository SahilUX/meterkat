import SwiftUI
import UIKit
import UserNotifications

/// The added providers, one row each, like the Clients page. The plus at the top right adds
/// one; the button beside it sorts and reorders. Pushed from "Providers and alerts".
struct ProvidersSettingsView: View {
    @EnvironmentObject private var store: UsageStore
    @State private var isAdding = false
    @State private var editMode: EditMode = .inactive

    var body: some View {
        let providers = store.addedProviders
        List {
            PageHeader("Providers", subtitle: providers.isEmpty ? nil : "Shown in the app, widgets and alerts")
            if providers.isEmpty {
                BrandSection {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("No providers yet")
                            .brandFont(.label)
                            .foregroundStyle(Brand.ink)
                        MetaText("Add one with the plus at the top.")
                    }
                    .padding(.vertical, 8)
                }
            } else {
                BrandSection {
                    ForEach(providers) { provider in
                        NavigationLink(value: SettingsPage.provider(provider)) {
                            SettingsRowLabel(title: provider.displayName, subtitle: provider.statusSummary(in: store.snapshot)) {
                                ProviderLogo(providerID: provider.rawValue)
                            }
                        }
                    }
                    .onMove { source, destination in
                        var moved = providers
                        moved.move(fromOffsets: source, toOffset: destination)
                        var settings = store.settings
                        settings.reorder(to: moved)
                        store.updateSettings(settings)
                    }
                }
            }
        }
        .environment(\.editMode, $editMode)
        .brandList(minRowHeight: 72)
        .brandHeaderPage("Providers")
        .toolbar {
            if editMode.isEditing {
                ToolbarItem(placement: .primaryAction) {
                    Button("Done") { withAnimation { editMode = .inactive } }
                }
            } else {
                if providers.count > 1 {
                    if #available(iOS 26.0, *) {
                        ToolbarItem(placement: .topBarTrailing) { sortMenu }.sharedBackgroundVisibility(.hidden)
                    } else {
                        ToolbarItem(placement: .topBarTrailing) { sortMenu }
                    }
                }
                PhoneAddToolbar(accessibilityLabel: "Add a provider") { isAdding = true }
            }
        }
        .sheet(isPresented: $isAdding) { AddProviderSheet() }
        #if DEBUG
        .onAppear { if DebugLaunch.screen == "settings.providers.add" { isAdding = true } }
        #endif
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort by", selection: sort(\.key)) {
                ForEach(ProviderSort.Key.allCases) { Text($0.label).tag($0) }
            }
            if store.settings.providerSort.key != .manual {
                let labels = store.settings.providerSort.directionLabels
                Picker("Direction", selection: sort(\.descending)) {
                    Text(labels.ascending).tag(false)
                    Text(labels.descending).tag(true)
                }
            }
            Button("Reorder", systemImage: "line.3.horizontal") { withAnimation { editMode = .active } }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .foregroundStyle(Brand.ink)
        }
        .accessibilityLabel("Sort providers")
        .accessibilityValue(store.settings.providerSort.key.label)
    }

    private func sort<Value>(_ keyPath: WritableKeyPath<ProviderSort, Value>) -> Binding<Value> {
        Binding {
            store.settings.providerSort[keyPath: keyPath]
        } set: { value in
            var settings = store.settings
            settings.providerSort[keyPath: keyPath] = value
            withAnimation { store.updateSettings(settings) }
        }
    }
}

/// The providers not added yet, the ones ready on a paired computer first. One tap adds one.
private struct AddProviderSheet: View {
    @EnvironmentObject private var store: UsageStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let added = store.addedProviders
        let providers = ProviderID.signedInFirst(in: store.snapshot).filter { !added.contains($0) }
        NavigationStack {
            List {
                PageHeader("Add a provider")
                BrandSection {
                    if providers.isEmpty {
                        MetaText("Every provider Meterkat supports is already added.")
                    }
                    ForEach(providers) { provider in
                        Button {
                            store.setAdded(true, provider)
                            dismiss()
                        } label: {
                            SettingsRowLabel(title: provider.displayName, subtitle: provider.setupHint(in: store.snapshot)) {
                                ProviderLogo(providerID: provider.rawValue)
                            }
                        }
                        .accessibilityHint("Adds it to your providers")
                    }
                }
            }
            .brandList(minRowHeight: 72)
            .brandHeaderPage("Add a provider")
            .toolbar { PhoneDismissToolbar() }
        }
        .presentationDetents([.medium, .large])
        .brandSheet()
    }
}

/// One provider's page: its plan, a way into its alerts, and turning it off.
struct ProviderSettingsView: View {
    @EnvironmentObject private var store: UsageStore
    @Environment(\.dismiss) private var dismiss
    let provider: ProviderID

    var body: some View {
        List {
            BrandSection {
                ProviderSettingsHeader(provider: provider)
            }

            if let usage = store.snapshot?.provider(provider), usage.isNoPlan || usage.status == "not_signed_in" {
                BrandSection {
                    Label(usage.error ?? provider.statusSummary(in: store.snapshot),
                          systemImage: usage.isNoPlan ? "info.circle" : "person.crop.circle.badge.questionmark")
                        .brandFont(.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if store.addedProviders.contains(provider) {
                BrandSection {
                    NavigationLink(value: SettingsPage.providerAlerts(provider)) {
                        SettingsRowLabel(title: "Alerts", subtitle: store.alertSummary(for: provider))
                    }
                }
                BrandSection(footer: "Takes \(provider.displayName) out of the app, widgets and alerts. Nothing is deleted, and you can add it again with the plus on the Providers page.") {
                    Button("Turn off \(provider.displayName)") {
                        dismiss()
                        store.setAdded(false, provider)
                    }
                }
            } else {
                BrandSection {
                    Button("Add \(provider.displayName)") { store.setAdded(true, provider) }
                }
            }
        }
        .brandList()
        .brandNavigationTitle(provider.displayName)
    }
}

/// Logo, name and plan, e.g. "Claude · Max plan". Tops a provider's page and
/// its alerts page.
private struct ProviderSettingsHeader: View {
    @EnvironmentObject private var store: UsageStore
    let provider: ProviderID

    @ScaledMetric(relativeTo: .title3) private var logoSize: CGFloat = 32

    var body: some View {
        HStack(spacing: 14) {
            ProviderLogo(providerID: provider.rawValue)
                .frame(width: logoSize, height: logoSize)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(provider.displayName)
                    .brandFont(.section)
                    .foregroundStyle(Brand.ink)
                MetaText(provider.statusSummary(in: store.snapshot))
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// Notification permission, then every turned-on provider's alerts. Pushed
/// from "Providers and alerts" on the Settings root.
struct AlertsSettingsView: View {
    @EnvironmentObject private var store: UsageStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined

    var body: some View {
        List {
            permissionSection
            providersSection
        }
        .brandList()
        .brandNavigationTitle("Alerts")
        .task { await refreshNotificationStatus() }
        .onChange(of: scenePhase) { _, phase in
            // Picks up a change made in iOS Settings.
            if phase == .active { Task { await refreshNotificationStatus() } }
        }
    }

    private var permissionSection: some View {
        BrandSection(footer: notificationFooter) {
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
        default: return "Choose which alerts each provider sends below."
        }
    }

    @ViewBuilder private var providersSection: some View {
        let providers = store.addedProviders
        if providers.isEmpty {
            BrandSection("Providers") {
                MetaText("No providers are added, so no alerts are sent. Add them under Providers.")
            }
        } else {
            BrandSection("Providers") {
                ForEach(providers) { provider in
                    NavigationLink(value: SettingsPage.providerAlerts(provider)) {
                        SettingsRowLabel(title: provider.displayName, subtitle: store.alertSummary(for: provider)) {
                            ProviderLogo(providerID: provider.rawValue)
                        }
                    }
                }
            }
        }
    }

    private func refreshNotificationStatus() async {
        notificationStatus = await NotificationManager.authorizationStatus()
    }
}

/// One provider's limit alert and which resets to announce.
struct ProviderAlertsView: View {
    @EnvironmentObject private var store: UsageStore
    let provider: ProviderID

    private var settings: ProviderSettings { store.settings[provider] }

    var body: some View {
        List {
            BrandSection {
                ProviderSettingsHeader(provider: provider)
            }

            if settings.enabled {
                limitSection
                resetSection
            } else {
                BrandSection {
                    MetaText("\(provider.displayName) isn't added, so it sends no alerts. Add it under Providers to choose its alerts.")
                }
            }
        }
        .brandList()
        .brandNavigationTitle("\(provider.displayName) alerts")
    }

    private var limitSection: some View {
        BrandSection("Limit alert", footer: "Applies to each of \(provider.displayName)'s limits, once per reset cycle.") {
            Toggle("Alert when nearing the limit", isOn: store.binding(provider, \.limitAlerts).animation())
            ThresholdSlider(value: settings.limitThreshold, mode: store.settings.barMode) { threshold in
                store.updateSettings(for: provider) { $0.limitThreshold = threshold }
            }
            .disabled(!settings.limitAlerts)
            .opacity(settings.limitAlerts ? 1 : 0.4)
        }
    }

    private var resetSection: some View {
        BrandSection("Reset alerts", footer: "A notification when a limit you've used refreshes.") {
            ForEach(provider.resetAlertOptions(in: store.snapshot)) { option in
                Toggle(option.title, isOn: store.resetBinding(provider, option.windowID))
            }
        }
    }
}

/// "Alert at 80% used" (or "20% left") over a slider. Follows the finger
/// locally and reports the value once the drag ends, so alerts aren't
/// re-evaluated on every tick. The value is always the percent used.
struct ThresholdSlider: View {
    var value: Double
    var mode: BarMode = .used
    var onCommit: (Double) -> Void

    @State private var draft: Double?
    @State private var isDragging = false

    private let range = ProviderSettings.thresholdRange

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Alert at \(mode.percentText(used: draft ?? value))")
                .brandFont(.body)
                .monospacedDigit()
            Slider(value: binding, in: range, step: ProviderSettings.thresholdStep) {
                Text("Alert threshold")
            } minimumValueLabel: {
                Text(UsageFormat.percent(mode.value(used: range.lowerBound)))
            } maximumValueLabel: {
                Text(UsageFormat.percent(mode.value(used: range.upperBound)))
            } onEditingChanged: { editing in
                isDragging = editing
                if !editing { commit() }
            }
            .brandFont(.meta)
            .foregroundStyle(Brand.inkSecondary)
            .accessibilityValue(mode.percentText(used: draft ?? value))
        }
        .padding(.vertical, 2)
    }

    private var binding: Binding<Double> {
        Binding {
            draft ?? value
        } set: { newValue in
            draft = newValue
            // VoiceOver adjustments don't report a drag; save them right away.
            if !isDragging { commit() }
        }
    }

    private func commit() {
        guard let draft else { return }
        if draft != value { onCommit(draft) }
        self.draft = nil
    }
}

extension UsageStore {
    var addedProviders: [ProviderID] { settings.addedProviders(in: snapshot) }

    func setAdded(_ added: Bool, _ provider: ProviderID) {
        var newSettings = settings
        newSettings.setAdded(added, provider, in: snapshot)
        withAnimation { updateSettings(newSettings) }
    }

    /// How many of the reset alerts offered for `provider` are on.
    func announcedResetCount(for provider: ProviderID) -> Int {
        provider.resetAlertOptions(in: snapshot).filter { settings[provider].announcesReset(of: $0.windowID) }.count
    }

    /// One line for alert rows: "Alert at 80% used · 2 reset alerts", or "No alerts".
    func alertSummary(for provider: ProviderID) -> String {
        let providerSettings = settings[provider]
        var parts: [String] = []
        if providerSettings.limitAlerts {
            parts.append("Alert at \(settings.barMode.percentText(used: providerSettings.limitThreshold))")
        }
        let resets = announcedResetCount(for: provider)
        if resets > 0 { parts.append("\(resets) reset \(resets == 1 ? "alert" : "alerts")") }
        return parts.isEmpty ? "No alerts" : parts.joined(separator: " · ")
    }

    /// Changes one provider's settings through `updateSettings`, asking for
    /// notification permission when an alert gets turned on.
    func updateSettings(for provider: ProviderID, _ change: (inout ProviderSettings) -> Void) {
        var newSettings = settings
        change(&newSettings[provider])
        let old = settings[provider]
        let new = newSettings[provider]
        let addsAlerts = (new.limitAlerts && !old.limitAlerts) || !new.resetAlertWindows.isSubset(of: old.resetAlertWindows)
        updateSettings(newSettings)
        if addsAlerts {
            Task { await NotificationManager.requestAuthorization() }
        }
    }

    func binding(_ provider: ProviderID, _ keyPath: WritableKeyPath<ProviderSettings, Bool>) -> Binding<Bool> {
        Binding {
            self.settings[provider][keyPath: keyPath]
        } set: { value in
            self.updateSettings(for: provider) { $0[keyPath: keyPath] = value }
        }
    }

    /// Whether resets of the window with this id are announced for `provider`.
    func resetBinding(_ provider: ProviderID, _ windowID: String) -> Binding<Bool> {
        Binding {
            self.settings[provider].announcesReset(of: windowID)
        } set: { isOn in
            self.updateSettings(for: provider) { settings in
                if isOn {
                    settings.resetAlertWindows.insert(windowID)
                } else {
                    settings.resetAlertWindows.remove(windowID)
                }
            }
        }
    }
}

extension ProviderID {
    /// Whether the companion reports this provider as signed in, whatever
    /// the plan or the last fetch's outcome.
    func isSignedIn(in snapshot: UsageSnapshot?) -> Bool {
        guard let usage = snapshot?.provider(self) else { return false }
        return usage.status != "not_signed_in"
    }

    /// Every provider, the ones signed in on the companion first, each group
    /// in `allCases` order. Plain `allCases` before the first fetch.
    static func signedInFirst(in snapshot: UsageSnapshot?) -> [ProviderID] {
        guard snapshot != nil else { return allCases }
        return allCases.filter { $0.isSignedIn(in: snapshot) } + allCases.filter { !$0.isSignedIn(in: snapshot) }
    }

    /// Providers the companion reads an API key or token for, rather than
    /// an app's login.
    var usesAPIKey: Bool {
        self == .openrouter || self == .zai || self == .deepseek || self == .tokenharbor
    }

    /// What the Add list says about a provider: what's still needed on the computer, or its plan.
    func setupHint(in snapshot: UsageSnapshot?) -> String {
        if let snapshot, !snapshot.providers.isEmpty, snapshot.provider(self) == nil {
            return "Not reported by your computer. Check it's turned on there."
        }
        guard let snapshot, let usage = snapshot.provider(self), usage.status != "not_signed_in" else {
            return usesAPIKey ? "Needs an API key on your computer" : "Needs a sign-in on your computer"
        }
        return statusSummary(in: snapshot)
    }

    /// One line for settings rows, e.g. "Max plan" or "Not signed in on companion".
    func statusSummary(in snapshot: UsageSnapshot?) -> String {
        guard let snapshot else { return "No usage fetched yet" }
        guard let usage = snapshot.provider(self) else { return "Not reported by companion" }
        switch usage.status {
        case "ok":
            guard let plan = usage.planLabel else { return "Signed in" }
            // OpenRouter reports "free" or "paid": whether credits were ever bought.
            return self == .openrouter ? "\(plan) tier" : "\(plan) plan"
        case "not_signed_in":
            return usesAPIKey ? "No API key on companion" : "Not signed in on companion"
        case "no_plan":
            return self == .opencode ? "No Go plan" : "No plan with limits"
        default:
            return "Couldn't fetch usage"
        }
    }
}
