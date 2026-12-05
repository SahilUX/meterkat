import AppKit
import SwiftUI

enum MainWindow {
    static let id = "main"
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

/// The main window: a sidebar with Usage, Machines and Settings. First-run
/// setup takes the whole window until it's done.
struct DashboardView: View {
    @EnvironmentObject private var model: CompanionModel
    @AppStorage(Prefs.setupDone) private var setupDone = false
    @AppStorage(Prefs.mainSection) private var section = MainSection.usage
    @State private var showsPairing = false
    /// For `--render-window`: no scroll view and a fixed clock.
    var snapshotDate: Date?

    var body: some View {
        Group {
            if !setupDone && snapshotDate == nil {
                SetupView()
            } else if snapshotDate != nil {
                // An offscreen render draws a split view blank, so the
                // preview lays the same two columns side by side.
                HStack(spacing: 0) {
                    previewSidebar.frame(width: 200)
                    Divider()
                    detailColumn
                }
            } else {
                NavigationSplitView {
                    sidebar.navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 260)
                } detail: {
                    detailColumn
                }
                .toolbar { toolbarButtons }
            }
        }
        .frame(minWidth: 820, minHeight: 520)
        .navigationTitle("Meterkat")
        .navigationSubtitle(model.host ?? "This Mac")
        .onAppear { if snapshotDate == nil { Task { await model.refresh() } } }
    }

    private var sidebar: some View {
        List(selection: Binding(get: { section }, set: { if let new = $0 { section = new } })) {
            ForEach(MainSection.allCases) { item in
                Label(item.title, systemImage: item.symbol).tag(item)
            }
        }
        .listStyle(.sidebar)
    }

    /// The sidebar as drawn in a render: an offscreen window paints the
    /// selected row's highlight solid black.
    private var previewSidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(MainSection.allCases) { item in
                Label(item.title, systemImage: item.symbol)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(item == section ? Color.primary.opacity(0.1) : .clear,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            Spacer()
        }
        .padding(10)
        .frame(maxHeight: .infinity)
        .background(.background.secondary)
    }

    private var detailColumn: some View {
        detail
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Brand.ground)
    }

    @ViewBuilder
    private var detail: some View {
        switch section {
        case .usage:
            UsagePage(snapshotDate: snapshotDate)
        case .machines:
            MachinesSettings()
        case .settings:
            SettingsPage()
        }
    }

    @ToolbarContentBuilder
    private var toolbarButtons: some ToolbarContent {
        ToolbarItemGroup {
            Button { Task { await model.refresh(force: true) } } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .help("Refresh")
            .disabled(model.isRefreshing)
            Button { showsPairing.toggle() } label: {
                Label("Pair iPhone", systemImage: "qrcode")
            }
            .help("Pair iPhone")
            .popover(isPresented: $showsPairing, arrowEdge: .bottom) {
                PairingSection()
                    .padding(16)
                    .frame(width: 300)
                    .background(Brand.ground)
            }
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
        }
        .sheet(item: $costs) { costs in
            APICostSheet(providerKey: costs.providerKey) { self.costs = nil }
                .frame(width: 560, height: 680)
                .brandContext(.macWindow)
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
        .padding(.top, 24)
        .padding(.bottom, 40)
        .frame(maxWidth: 1200, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .brandContext(.macWindow)
    }

    private func page(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 32) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Usage")
                        .brandFont(.title)
                        .foregroundStyle(Brand.ink)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 16)
                    ConnectionStatus(now: now)
                }
                if model.snapshot != nil, !model.providers.isEmpty {
                    UsageGraphLegend()
                }
            }
            StatusBanner()
            if let notice = model.nextLimit(now: now) {
                NextLimitNotice(notice: notice) { selection = notice.selection }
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
