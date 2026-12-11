import AppKit
import SwiftUI

enum MainWindow {
    static let id = "main"

    /// Settings lives only in the main window, as its Settings page: there
    /// is no separate Settings window. ⌘, (the app menu's Settings…), Check
    /// for Updates… and the popover's Settings button all come here, so only
    /// one Settings ever shows. `open` is SwiftUI's `openWindow(id: id)`.
    @MainActor
    static func showSettings(tab: SettingsTab? = nil, open: () -> Void) {
        let defaults = UserDefaults.standard
        if let tab { defaults.set(tab.rawValue, forKey: SettingsTab.storageKey) }
        defaults.set(MainSection.settings.rawValue, forKey: Prefs.mainSection)
        AppDelegate.present(open)
    }
}

enum AboutWindow {
    static let id = "about"
}

/// The main window's sidebar sections.
enum MainSection: String, CaseIterable, Identifiable {
    case usage
    case machines
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .usage: return "Usage"
        case .machines: return "Machines"
        case .settings: return "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .usage: return "gauge.with.needle"
        case .machines: return "server.rack"
        case .settings: return "gearshape"
        }
    }
}

/// Native sidebar and toolbar for Usage, Machines and Settings.
/// First-run setup takes the window until complete, except when Settings is open.
struct DashboardView: View {
    @EnvironmentObject private var model: CompanionModel
    @EnvironmentObject private var machines: MachinesModel
    @AppStorage(Prefs.setupDone) private var setupDone = false
    @AppStorage(Prefs.mainSection) private var section = MainSection.usage
    @AppStorage(Prefs.sidebarShown) private var sidebarShown = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// For `--render-window`: no scroll view and a fixed clock.
    var snapshotDate: Date?
    /// The Machines page on show: the list, a machine or one of its devices.
    @State private var machinesRoute: MachinesRoute
    @State private var addingMachine = false
    @State private var renamingMachine: MachinesModel.Machine?

    init(snapshotDate: Date? = nil, machinesRoute: MachinesRoute = .list) {
        self.snapshotDate = snapshotDate
        _machinesRoute = State(initialValue: machinesRoute)
    }

    var body: some View {
        Group {
            if !setupDone && section != .settings && snapshotDate == nil {
                SetupView()
                    .padding(.top, MacChrome.titleBarHeight)
            } else {
                NavigationSplitView(columnVisibility: Binding(
                    get: { sidebarShown ? .all : .detailOnly },
                    set: { sidebarShown = $0 != .detailOnly }
                )) {
                    List(selection: Binding<MainSection?>(
                        get: { section }, set: { if let value = $0 { section = value } }
                    )) {
                        ForEach(MainSection.allCases) { destination in
                            Label(destination.title, systemImage: destination.symbol)
                                .tag(destination)
                        }
                    }
                    .listStyle(.sidebar)
                    .navigationTitle("Meterkat")
                } detail: {
                    detailColumn
                }

            }
        }
        .background(Brand.ground)
        .frame(minWidth: 820, minHeight: 520)
        .brandContext(.macWindow)
        .macBrandChrome()
        .navigationTitle("Meterkat")
        .containerBackground(Brand.ground, for: .window)
        .onAppear { if snapshotDate == nil { Task { await model.refresh() } } }
        // Coming back to Machines starts at its list, as a fresh page would.
        .onChange(of: section) { machinesRoute = .list }
        .sheet(isPresented: $addingMachine) {
            AddMachineSheet().brandContext(.macWindow).macBrandChrome()
        }
        .sheet(item: $renamingMachine) { machine in
            RenameMachineSheet(machine: machine).brandContext(.macWindow).macBrandChrome()
        }
    }

    private var detailColumn: some View {
        detail
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Brand.ground)
            .navigationTitle(headerTitle)
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    if section == .machines, machinesRoute != .list {
                        Button { machinesRoute = machinesRoute.parent } label: {
                            Label("Back", systemImage: "chevron.left")
                        }
                        .keyboardShortcut("[", modifiers: .command)
                        .help(backTitle)
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    if section == .machines, machinesRoute == .list {
                        Button { addingMachine = true } label: { Label("Add a machine", systemImage: "plus") }
                            .keyboardShortcut("n", modifiers: .command)
                    } else if section == .machines, case .machine(let id) = machinesRoute,
                              let machine = machines.machine(for: id) {
                        Button { renamingMachine = machine } label: { Label("Rename", systemImage: "pencil") }
                    } else if !setupDone && snapshotDate == nil {
                        Button("Back to setup") { section = .usage }
                    }
                }
            }
    }

    /// The section's name, or on a machine's or a device's page that thing's name: the page's hero.
    private var headerTitle: String {
        guard section == .machines else { return section.title }
        switch machinesRoute {
        case .list: return section.title
        case .machine(let id):
            return machines.name(for: id)
        case .device(let machine, let device):
            return machines.status(for: machine).devices?.devices.first { $0.id == device }?.name ?? "Device"
        }
    }

    private var backTitle: String {
        switch machinesRoute.parent {
        case .machine(let id): return "Back to \(machines.name(for: id))"
        default: return "All machines"
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch section {
        case .usage:
            UsagePage(snapshotDate: snapshotDate)
        case .machines:
            MachinesSettings(route: $machinesRoute)
        case .settings:
            SettingsPage()
        }
    }
}

/// Usage: one scroll with every provider as a section, its windows' graphs
/// in an adaptive grid, then its API costs and tokens button.
struct UsagePage: View {
    @EnvironmentObject private var model: CompanionModel
    @AppStorage(Prefs.barMode) private var barMode = BarMode.used
    var snapshotDate: Date?
    @State private var selection: WindowSelection?
    @State private var costs: CostSelection?

    var body: some View {
        Group {
            if snapshotDate != nil {
                content
            } else {
                ScrollView { content }
            }
        }
        .sheet(item: $selection) { selection in
            WindowDetailView(selection: selection, mode: barMode) { self.selection = nil }
                .frame(width: 560, height: 680)
                .brandContext(.macWindow)
                .macBrandChrome()
        }
        .sheet(item: $costs) { costs in
            APICostSheet(providerKey: costs.providerKey) { self.costs = nil }
                .frame(width: 560, height: 680)
                .brandContext(.macWindow)
                .macBrandChrome()
        }
    }

    private var content: some View {
        Group {
            if let snapshotDate {
                page(now: snapshotDate)
            } else {
                TimelineView(.everyMinute) { page(now: $0.date) }
            }
        }
        .padding(.horizontal, 32)
        .padding(.top, 8)
        .padding(.bottom, 40)
        .frame(maxWidth: 1200, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .brandContext(.macWindow)
    }

    private func page(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 32) {
            // The title and connection status are in the window header. The
            // next limit to run out is the page's hero; the legend is a muted
            // key under it.
            StatusBanner()
            if let notice = model.nextLimit(now: now) {
                NextLimitNotice(notice: notice) { selection = notice.selection }
            }
            if model.snapshot != nil, !model.providers.isEmpty {
                UsageGraphLegend()
            }
            if model.snapshot == nil {
                message(model.state == .connecting
                        ? "Connecting to the companion…"
                        : "Usage shows here once the companion on this Mac is running.")
            } else if model.providers.isEmpty {
                message("No providers are turned on. Choose them in Settings > Providers.")
            }
            ForEach(model.providers, id: \.identityKey) { provider in
                WindowProviderSection(provider: provider, mode: barMode, now: now,
                                      showsAccount: model.hasSeveralAccounts(provider),
                                      onOpen: { window in
                                          selection = WindowSelection(providerKey: provider.identityKey,
                                                                      windowID: window.id)
                                      },
                                      onCosts: { costs = CostSelection(providerKey: provider.identityKey) })
            }
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .brandFont(.body)
            .foregroundStyle(Brand.inkSecondary)
    }
}

/// One provider in the main window.
struct WindowProviderSection: View {
    @EnvironmentObject private var model: CompanionModel
    let provider: ProviderUsage
    let mode: BarMode
    let now: Date
    var showsAccount = false
    let onOpen: (UsageWindow) -> Void
    let onCosts: () -> Void

    /// Two to four columns: the page is at most 1200 wide, and at least
    /// 820 minus the sidebar.
    private let columns = [GridItem(.adaptive(minimum: 260), spacing: 24, alignment: .top)]

    var body: some View {
        let freshness = model.freshness(for: provider, now: now)
        VStack(alignment: .leading, spacing: 16) {
            ProviderHeader(provider: provider, freshness: provider.isOK ? freshness.text : nil,
                           showsAccount: showsAccount, stacked: false)
            if provider.isOK {
                if provider.stale == true { ProviderStaleNote(provider: provider) }
                if provider.windows.isEmpty {
                    Text("No limits reported.")
                        .brandFont(.body)
                        .foregroundStyle(Brand.inkSecondary)
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 32) {
                        ForEach(provider.windows) { window in
                            WindowGraph(provider: provider, window: window, mode: mode, now: now,
                                        chartHeight: 120, freshness: freshness) { onOpen(window) }
                        }
                    }
                }
                if let details = provider.details, !details.isEmpty {
                    detailsList(details)
                }
            } else {
                ProviderProblem(provider: provider)
                    .frame(maxWidth: 640, alignment: .leading)
            }
            if hasCosts {
                Button(action: onCosts) {
                    HStack(spacing: 4) {
                        Text("API costs and tokens")
                        Image(systemName: "chevron.right").imageScale(.small)
                    }
                }
                .buttonStyle(PlainActionStyle())
                .help("Estimated cost at API rates, and token counts")
            }
        }
    }

    private var hasCosts: Bool {
        provider.apiCost != nil || provider.breakdown?.rows.contains { $0.percent > 0 } == true
    }

    /// The provider's extra facts ("Extra usage: Off · $0.00 of $50.00").
    private func detailsList(_ details: [ProviderDetail]) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 4) {
            ForEach(details) { detail in
                GridRow {
                    Text(detail.label)
                        .foregroundStyle(Brand.inkSecondary)
                    Text(detail.value)
                        .foregroundStyle(Brand.ink)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .brandFont(.meta)
    }
}
