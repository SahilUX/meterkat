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

/// The main window: the brand sidebar with Usage, Machines and Settings, and
/// a header row over the section. The title bar is hidden (the traffic
/// lights float over the sidebar), so nothing in the window is stock chrome.
/// First-run setup takes the whole window until it's done, except when the
/// user opens Settings.
struct DashboardView: View {
    @EnvironmentObject private var model: CompanionModel
    @AppStorage(Prefs.setupDone) private var setupDone = false
    @AppStorage(Prefs.mainSection) private var section = MainSection.usage
    @AppStorage(Prefs.sidebarShown) private var sidebarShown = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// For `--render-window`: no scroll view and a fixed clock.
    var snapshotDate: Date?

    var body: some View {
        Group {
            if !setupDone && section != .settings && snapshotDate == nil {
                SetupView()
                    .padding(.top, MacChrome.titleBarHeight)
            } else {
                HStack(spacing: 0) {
                    if sidebarShown {
                        BrandSidebar(section: $section, host: model.host ?? "This Mac")
                            .transition(.move(edge: .leading))
                    }
                    detailColumn
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: sidebarShown)
            }
        }
        .background(Brand.ground)
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 820, minHeight: 520)
        .brandContext(.macWindow)
        .macBrandChrome()
        .navigationTitle(section.title)
        .containerBackground(Brand.ground, for: .window)
        .onAppear { if snapshotDate == nil { Task { await model.refresh() } } }
    }

    private var detailColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            WindowHeader(title: section.title, now: snapshotDate ?? .now, isPreview: snapshotDate != nil) {
                if !setupDone && snapshotDate == nil {
                    Button("Back to setup") { section = .usage }
                        .padding(.trailing, 4)
                }
                if !sidebarShown {
                    Button { sidebarShown = true } label: { Image(systemName: "sidebar.left") }
                        .buttonStyle(IconButtonStyle())
                        .help("Show Sidebar (⌃⌘S)")
                        .accessibilityLabel("Show Sidebar")
                        .padding(.trailing, 4)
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
            // The title and connection status are in the window header.
            if model.snapshot != nil, !model.providers.isEmpty {
                UsageGraphLegend()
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
