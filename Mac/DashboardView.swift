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

/// Holds what an iPhone handed over until the main window opens it.
@MainActor
final class HandoffInbox: ObservableObject {
    static let shared = HandoffInbox()
    @Published var pending: PendingHandoff?

    @discardableResult
    func receive(_ activity: NSUserActivity) -> Bool {
        guard let target = HandoffTarget(activity) else { return false }
        pending = PendingHandoff(target: target)
        return true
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

/// The main window: the brand sidebar with Usage, Machines and Settings, and
/// a header row over the section. The title bar is hidden (the traffic
/// lights float over the sidebar), so nothing in the window is stock chrome.
/// First-run setup takes the whole window until it's done, except when the
/// user opens Settings.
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
    /// The Providers page in Settings: the list, a provider or the add sheet.
    @StateObject private var providersRoute = ProvidersRoute()
    @AppStorage(SettingsTab.storageKey) private var settingsTab = SettingsTab.connection
    @State private var usageSelection: WindowSelection?
    @Binding private var usageDetailPresented: Bool
    @ObservedObject private var handoff = HandoffInbox.shared
    /// A provider to scroll to on the Usage page.
    @State private var usageFocus: String?
    @AppStorage(Prefs.barMode) private var barMode = BarMode.used

    init(snapshotDate: Date? = nil, machinesRoute: MachinesRoute = .list,
         usageDetailPresented: Binding<Bool> = .constant(false)) {
        self.snapshotDate = snapshotDate
        _machinesRoute = State(initialValue: machinesRoute)
        _usageDetailPresented = usageDetailPresented
    }

    var body: some View {
        Group {
            if !setupDone && section != .settings && snapshotDate == nil {
                SetupView()
                    .padding(.top, MacChrome.titleBarHeight)
            } else {
                HStack(spacing: 0) {
                    if sidebarShown {
                        BrandSidebar(section: $section, host: model.host ?? "This Mac")
                            .focusSection()
                            .transition(.move(edge: .leading))
                    }
                    detailColumn.focusSection()
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: sidebarShown)
            }
        }
        .background(Brand.ground)
        .ignoresSafeArea(.container, edges: .top)
        .disabled(usageSelection != nil)
        .environment(\.isCoveredForKeyboard, usageSelection != nil)
        .accessibilityHidden(usageSelection != nil)
        .overlay {
            if let selection = usageSelection {
                GeometryReader { geometry in
                    ZStack {
                        Button { showUsageDetail(nil) } label: {
                            Color.black.opacity(0.5).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        // Escape and Done close it from the keyboard.
                        .focusable(false)
                        .accessibilityLabel("Close detail")

                        WindowDetailView(selection: selection, mode: barMode) { showUsageDetail(nil) }
                            .frame(width: min(560, max(0, geometry.size.width - 40)),
                                   height: min(680, max(0, geometry.size.height - 40)))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .shadow(radius: 20)
                            .brandContext(.macWindow)
                            .macBrandChrome()
                    }
                }
                .transition(.opacity)
            }
        }
        .frame(minWidth: 820, minHeight: 520)
        .brandContext(.macWindow)
        .macBrandChrome()
        .navigationTitle("Meterkat")
        .containerBackground(Brand.ground, for: .window)
        .onAppear { if snapshotDate == nil { Task { await model.refresh() } } }
        // Coming back to Machines starts at its list, as a fresh page would.
        .onChange(of: section) { machinesRoute = .list }
        .onChange(of: section) { providersRoute.openID = nil }
        .onChange(of: settingsTab) { providersRoute.openID = nil }
        .environmentObject(providersRoute)
        .onChange(of: section) { if section != .usage { showUsageDetail(nil) } }
        .userActivity(HandoffTarget.activityType, element: handoffTarget) { $0.fill($1) }
        .onContinueUserActivity(HandoffTarget.activityType) { handoff.receive($0) }
        .onChange(of: handoff.pending, initial: true) { startHandoff() }
        .onChange(of: model.snapshot?.generatedAt) { openHandoff() }
        .onDisappear { showUsageDetail(nil) }
        .sheet(isPresented: $addingMachine) {
            AddMachineSheet().brandContext(.macWindow).macBrandChrome()
        }
        .sheet(item: $renamingMachine) { machine in
            RenameMachineSheet(machine: machine).brandContext(.macWindow).macBrandChrome()
        }
    }

    /// What the iPhone can pick up from here.
    private var handoffTarget: HandoffTarget? {
        guard setupDone, snapshotDate == nil, section == .usage, model.snapshot != nil else { return nil }
        return HandoffTarget(providerKey: usageSelection?.providerKey, windowID: usageSelection?.windowID)
    }

    private func startHandoff() {
        guard let pending = handoff.pending, snapshotDate == nil else { return }
        guard setupDone, pending.isCurrent() else { return handoff.pending = nil }
        section = .usage
        openHandoff()
    }

    /// Opens what the iPhone was showing, or only the Usage page when that isn't here.
    private func openHandoff() {
        guard let pending = handoff.pending, snapshotDate == nil, model.snapshot != nil else { return }
        handoff.pending = nil
        // Whoever has moved to another section meanwhile stays there.
        guard pending.isCurrent(), section == .usage else { return }
        guard let found = pending.target.match(in: model.providers) else { return showUsageDetail(nil) }
        showUsageDetail(found.windowID.map { WindowSelection(providerKey: found.providerKey, windowID: $0) })
        usageFocus = found.providerKey
    }

    private func showUsageDetail(_ selection: WindowSelection?) {
        usageDetailPresented = selection != nil
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            usageSelection = selection
        }
    }

    private var detailColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            WindowHeader(title: headerTitle, now: snapshotDate ?? .now, isPreview: snapshotDate != nil) {
                if !setupDone && snapshotDate == nil {
                    Button("Back to setup") { section = .usage }
                        .padding(.trailing, 4)
                }
                if !sidebarShown {
                    Button { sidebarShown = true } label: { Image(systemName: "sidebar.left") }
                        .keyButtonStyle(IconButtonStyle())
                        .help("Show Sidebar (⌃⌘S)")
                        .accessibilityLabel("Show Sidebar")
                        .padding(.trailing, 4)
                }
                if section == .machines, machinesRoute != .list {
                    Button { machinesRoute = machinesRoute.parent } label: { Image(systemName: "chevron.left") }
                        .keyButtonStyle(IconButtonStyle())
                        .keyboardShortcut("[", modifiers: .command)
                        .help("\(backTitle) (⌘[)")
                        .accessibilityLabel(backTitle)
                }
            } accessory: {
                if section == .machines, case .machine(let id) = machinesRoute,
                   let machine = machines.machine(for: id) {
                    EditIconButton(accessibilityLabel: "Rename \(machine.name)") { renamingMachine = machine }
                        .help("Rename")
                }
            } trailing: {
                if section == .machines, machinesRoute == .list {
                    Button { addingMachine = true } label: { Image(systemName: "plus") }
                        .keyButtonStyle(IconButtonStyle())
                        .keyboardShortcut("n", modifiers: .command)
                        .help("Add a machine (⌘N)")
                        .accessibilityLabel("Add a machine")
                }
                if section == .settings, settingsTab == .providers, providersRoute.openID != nil,
                   providersRoute.openAccount == nil, providersRoute.canAddAccount {
                    Button { providersRoute.isAddingAccount = true } label: { Image(systemName: "plus") }
                        .keyButtonStyle(IconButtonStyle())
                        .keyboardShortcut("n", modifiers: .command)
                        .help("Add an account (⌘N)")
                        .accessibilityLabel("Add an account")
                }
                if section == .settings, settingsTab == .providers, providersRoute.openID == nil {
                    if providersRoute.canSort { ProviderSortMenu() }
                    Button { providersRoute.isAdding = true } label: { Image(systemName: "plus") }
                        .keyButtonStyle(IconButtonStyle())
                        .keyboardShortcut("n", modifiers: .command)
                        .help("Add a provider (⌘N)")
                        .accessibilityLabel("Add a provider")
                }
            }
            .padding(.horizontal, 32)
            .padding(.top, MacChrome.titleBarHeight + 12)
            .padding(.bottom, 8)
            // minHeight 0: the window's height wins, and a render's unscrolled
            // page runs off the bottom instead of pushing the header up.
            detail
                .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Brand.ground)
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
            UsagePage(snapshotDate: snapshotDate, selection: Binding(
                get: { usageSelection }, set: { showUsageDetail($0) }
            ), focus: $usageFocus)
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
    @Binding var selection: WindowSelection?
    /// The `identityKey` of a provider to scroll to; cleared once done.
    @Binding var focus: String?
    @State private var costs: CostSelection?

    var body: some View {
        Group {
            if snapshotDate != nil {
                content
            } else {
                ScrollViewReader { proxy in
                    RailScrollView { content }
                        .task(id: focus) {
                            guard let key = focus else { return }
                            proxy.scrollTo(key, anchor: .top)
                            focus = nil
                        }
                }
            }
        }
        // A handoff scrolls to its provider and mustn't leave another one's sheet on top.
        .onChange(of: focus) { if focus != nil { costs = nil } }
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
                OnScreenMinutes { page(now: $0) }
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
                    .railSection("Next limit")
            }
            if model.snapshot != nil, !model.providers.isEmpty {
                UsageGraphLegend()
            }
            if model.snapshot == nil {
                message(model.state == .connecting
                        ? "Connecting to Meterkat…"
                        : "Usage shows here once Meterkat is running on this Mac.")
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
                    .railSection(provider.numberedName, id: provider.identityKey)
            }
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .brandFont(.body)
            .foregroundStyle(Brand.inkSecondary)
    }
}

/// Two to four equal columns: the page is at most 1200 wide, and at least 820 minus the sidebar.
/// Not a `LazyVGrid`, which has no Tab stops for the graphs it hasn't scrolled to yet.
struct AdaptiveColumns: Layout {
    let minimum: CGFloat
    let spacing: CGFloat
    let rowSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = max(proposal.replacingUnspecifiedDimensions(by: CGSize(width: minimum, height: 0)).width, 1)
        let heights = rowHeights(width: width, subviews)
        return CGSize(width: width, height: heights.reduce(0, +) + rowSpacing * CGFloat(max(heights.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (count, column) = columns(width: bounds.width)
        var y = bounds.minY
        for (row, height) in rowHeights(width: bounds.width, subviews).enumerated() {
            for (index, subview) in subviews.dropFirst(row * count).prefix(count).enumerated() {
                subview.place(at: CGPoint(x: bounds.minX + CGFloat(index) * (column + spacing), y: y),
                              proposal: ProposedViewSize(width: column, height: nil))
            }
            y += height + rowSpacing
        }
    }

    private func columns(width: CGFloat) -> (count: Int, width: CGFloat) {
        // A proposal can be infinite, and more columns than this never fit a window.
        let count = min(max(Int(min((width + spacing) / (minimum + spacing), 100)), 1), 100)
        return (count, max((width - spacing * CGFloat(count - 1)) / CGFloat(count), 0))
    }

    private func rowHeights(width: CGFloat, _ subviews: Subviews) -> [CGFloat] {
        let (count, column) = columns(width: width)
        return stride(from: 0, to: subviews.count, by: count).map { start in
            subviews[start..<min(start + count, subviews.count)]
                .map { $0.sizeThatFits(ProposedViewSize(width: column, height: nil)).height }.max() ?? 0
        }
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
                    AdaptiveColumns(minimum: 260, spacing: 24, rowSpacing: 32) {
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
                .keyButtonStyle(PlainActionStyle())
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
