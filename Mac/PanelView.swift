import AppKit
import SwiftUI

/// The menu bar item's popover: every provider at once, each window as a
/// compact graph, a window's detail over the list on click, and a fixed
/// footer with Refresh, Open Meterkat, Settings and Quit.
struct PanelView: View {
    static let width: CGFloat = 320

    @EnvironmentObject private var model: CompanionModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(Prefs.barMode) private var barMode = BarMode.used
    /// For `--render-panel`: no scroll view (an offscreen render can't size
    /// one) and a fixed clock.
    var snapshotDate: Date?
    @State private var selection: WindowSelection?
    /// Measured heights of the provider list and of the header and footer.
    @State private var listHeight: CGFloat = 0
    @State private var chromeHeight: CGFloat = 0
    @State private var detailHeight: CGFloat = 0

    private let margin: CGFloat = 16

    init(snapshotDate: Date? = nil, selection: WindowSelection? = nil) {
        self.snapshotDate = snapshotDate
        _selection = State(initialValue: selection)
    }

    var body: some View {
        // The list stays underneath the detail, so it keeps its scroll position.
        main
            // While the detail is open the popover takes the detail's height.
            .frame(height: selection == nil || detailHeight == 0 ? nil : detailHeight, alignment: .top)
            .clipped()
            .opacity(selection == nil ? 1 : 0)
            .allowsHitTesting(selection == nil)
            // Off while the detail is open, so the footer's shortcuts (⌘R, ⌘O,
            // ⌘Q) and the focusable graphs can't act behind it. The detail is
            // an overlay added after this, so its Done and Escape still work.
            .disabled(selection != nil)
            .environment(\.isCoveredForKeyboard, selection != nil)
            .accessibilityHidden(selection != nil)
            .overlay(alignment: .top) {
                if let selection {
                    WindowDetailView(selection: selection, mode: barMode, snapshotDate: snapshotDate, scrolls: false) {
                        show(nil)
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                }
            }
            .onPreferenceChange(DetailHeightKey.self) { detailHeight = $0 }
        .frame(width: Self.width)
        .background(Brand.ground)
        .brandContext(.macPopover)
        .macBrandChrome()
        .onPreferenceChange(ListHeightKey.self) { listHeight = $0 }
        .onPreferenceChange(ChromeHeightKey.self) { chromeHeight = $0 }
        .onAppear { if snapshotDate == nil { Task { await model.refresh() } } }
        .onDisappear { if snapshotDate == nil { selection = nil } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            if snapshotDate == nil { Task { await model.refresh() } }
        }
    }

    private func show(_ window: WindowSelection?) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { selection = window }
    }

    private var main: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .focusSection()
                .padding([.horizontal, .top], margin)
                .padding(.bottom, 12)
                .reportHeight(ChromeHeightKey.self)
            if snapshotDate != nil {
                list
            } else {
                ScrollView {
                    list.reportHeight(ListHeightKey.self)
                }
                .frame(height: listViewportHeight)
                .softScrollEdges()
                .focusSection()
            }
            footer
                .focusSection()
                .reportHeight(ChromeHeightKey.self)
        }
    }

    /// The list scrolls once the whole panel would outgrow the screen, so
    /// the footer under it stays reachable.
    private var listViewportHeight: CGFloat {
        let screen = NSScreen.main?.visibleFrame.height ?? 800
        // 20 pt of the screen stays clear below the menu bar and at the bottom.
        let room = screen - 20 - chromeHeight
        return min(listHeight, max(room, 200))
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            AmberGaugeTile(size: 24)
            Text("Meterkat")
                .brandFont(.title)
                .foregroundStyle(Brand.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            ConnectionStatus(now: snapshotDate ?? .now)
        }
    }

    @ViewBuilder
    private var list: some View {
        if let snapshotDate {
            providerList(now: snapshotDate)
        } else {
            OnScreenMinutes { providerList(now: $0) }
        }
    }

    private func providerList(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 32) {
            // Shows only when an update is ready, running, failed or just finished.
            UpdateBanner()
            if let notice = model.nextLimit(now: now) {
                NextLimitNotice(notice: notice) { show(notice.selection) }
            }
            if model.snapshot == nil {
                emptyText(model.state == .connecting
                          ? "Connecting to the companion…"
                          : "Usage shows here once the companion on this Mac is running.")
            } else if model.providers.isEmpty {
                emptyText("No providers are turned on. Choose them in Settings > Providers.")
            }
            // Stable ids, so a background refresh keeps the scroll position.
            ForEach(model.providers, id: \.identityKey) { provider in
                PanelProviderSection(provider: provider, mode: barMode, now: now,
                                     showsAccount: model.hasSeveralAccounts(provider)) { window in
                    show(WindowSelection(providerKey: provider.identityKey, windowID: window.id))
                }
            }
        }
        .padding(.horizontal, margin)
        .padding(.top, 4)
        .padding(.bottom, margin)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func emptyText(_ text: String) -> some View {
        Text(text)
            .brandFont(.body)
            .foregroundStyle(Brand.inkSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 12) {
            StatusBanner()
            HStack(spacing: 16) {
                Button { Task { await model.refresh(force: true) } } label: {
                    HStack(spacing: 4) {
                        if model.isRefreshing && snapshotDate == nil {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text("Refresh")
                    }
                }
                .keyboardShortcut("r")
                .disabled(model.isRefreshing)
                .help("Refresh (⌘R)")
                Button {
                    AppDelegate.present { openWindow(id: MainWindow.id) }
                } label: {
                    Text("Open Meterkat")
                }
                .keyboardShortcut("o")
                .help("Open the Meterkat window (⌘O)")
                Spacer(minLength: 8)
                Button {
                    MainWindow.showSettings { openWindow(id: MainWindow.id) }
                } label: {
                    Image(systemName: "gearshape").fontWeight(.medium)
                }
                .keyboardShortcut(",")
                .help("Settings (⌘,)")
                .accessibilityLabel("Settings")
                Button("Quit") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
                    .help("Quit Meterkat (⌘Q)")
            }
            .keyButtonStyle(PlainActionStyle())
        }
        .padding(.horizontal, margin)
        .padding(.top, 12)
        .padding(.bottom, 14)
    }
}

/// One provider in the popover: its heading, then each window's graph, or
/// why it has none.
struct PanelProviderSection: View {
    @EnvironmentObject private var model: CompanionModel
    let provider: ProviderUsage
    let mode: BarMode
    let now: Date
    var showsAccount = false
    let onOpen: (UsageWindow) -> Void

    var body: some View {
        let freshness = model.freshness(for: provider, now: now)
        VStack(alignment: .leading, spacing: 12) {
            ProviderHeader(provider: provider, freshness: provider.isOK ? freshness.text : nil,
                           showsAccount: showsAccount)
            if provider.isOK {
                if provider.stale == true { ProviderStaleNote(provider: provider) }
                if provider.windows.isEmpty {
                    Text("No limits reported.")
                        .brandFont(.meta)
                        .foregroundStyle(Brand.inkSecondary)
                }
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(provider.windows) { window in
                        WindowGraph(provider: provider, window: window, mode: mode, now: now, chartHeight: 72,
                                    freshness: freshness) { onOpen(window) }
                    }
                }
            } else {
                ProviderProblem(provider: provider, lineLimit: 4)
            }
        }
    }
}

/// What's wrong with the link to the companion, with the way to fix it:
/// Set Up when it isn't installed, Start when it isn't running.
struct StatusBanner: View {
    @EnvironmentObject private var model: CompanionModel
    @Environment(\.openWindow) private var openWindow
    @AppStorage(Prefs.setupDone) private var setupDone = false
    @AppStorage(Prefs.mainSection) private var section = MainSection.usage

    var body: some View {
        switch model.state {
        case .notInstalled, .offline where !Launchd.isInstalled:
            row("The companion isn't set up on this Mac.", symbol: "exclamationmark.triangle") {
                Button("Set Up…") {
                    section = .usage  // Settings stays open during setup
                    setupDone = false
                    AppDelegate.present { openWindow(id: MainWindow.id) }
                }
            }
        case .offline:
            row("Can't reach the companion. It isn't running.", symbol: "bolt.horizontal.circle",
                note: model.startMessage) {
                Button("Start") { model.startCompanion() }
            }
        case .failed(let message):
            row(message, symbol: "exclamationmark.triangle") { EmptyView() }
        default:
            EmptyView()
        }
    }

    private func row<Action: View>(_ text: String, symbol: String, note: String? = nil,
                                   @ViewBuilder action: () -> Action) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(text).brandFont(.body)
                if let note { Text(note).brandFont(.meta).foregroundStyle(Brand.inkSecondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            action()
                .keyButtonStyle(PlainActionStyle())
                .fontWeight(.semibold)
        }
        .foregroundStyle(Brand.ink)
    }
}

/// Height of the provider list in the panel.
struct ListHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Combined height of the panel sections above and below the list.
struct ChromeHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value += nextValue() }
}

extension View {
    /// Reports this view's height through `key`.
    func reportHeight<Key: PreferenceKey>(_ key: Key.Type) -> some View where Key.Value == CGFloat {
        background(GeometryReader { Color.clear.preference(key: key, value: $0.size.height) })
    }
}
