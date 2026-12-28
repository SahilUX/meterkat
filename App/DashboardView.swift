import SwiftUI

/// The Usage tab: "Meterkat" and the selected provider, then every window
/// that provider reports as a graph. The provider selector is pinned above the
/// tab bar, or on the iPhone Duo sits in the system's side bar (`ProviderSideBar.swift`).
/// `docs/design-system.md` is the spec.
struct DashboardView: View {
    @EnvironmentObject private var store: UsageStore
    /// The window whose detail sheet is open.
    @State private var detail: WindowDetail?
    /// The provider whose API costs and tokens sheet is open.
    @State private var costs: CostSelection?
    /// The `identityKey` of the provider whose page is showing.
    @AppStorage("dashboardProvider") private var selectedKey = ""
    /// Where the iPhone Duo's fold and the page lie. Kept here, above the page's scroll view,
    /// so a newly selected provider's page draws its two columns on its first frame.
    @State private var foldGeometry = FoldColumnsGeometry()

    var body: some View {
        Group {
            if store.showsUsage {
                content
            } else {
                NotPairedView()
            }
        }
        .clearsWindowControls()
        .background(Brand.ground)
        // An alert or widget tap that opens another provider mustn't leave this one's sheet on top.
        .onChange(of: selectedKey) {
            if detail?.providerKey != selectedKey { detail = nil }
            costs = nil
        }
        .onChange(of: store.handoff, initial: true) { openHandoff() }
        .onChange(of: store.snapshot?.generatedAt) { openHandoff() }
        .sheet(item: $detail) { detail in
            WindowDetailSheet(detail: detail)
                .environmentObject(store)
        }
        .sheet(item: $costs) { costs in
            APICostSheet(providerKey: costs.providerKey)
                .environmentObject(store)
        }
    }

    /// Opens what the Mac was showing, or leaves this page as it is when that isn't here.
    private func openHandoff() {
        guard let pending = store.handoff, store.snapshot != nil else { return }
        store.handoff = nil
        // Whoever has moved to Settings meanwhile stays there.
        guard pending.isCurrent(), store.selectedTab == .dashboard, !store.isDemo,
              let found = pending.target.match(in: store.visibleProviders) else { return }
        selectedKey = found.providerKey
        costs = nil
        detail = found.windowID.map { WindowDetail(providerKey: found.providerKey, windowID: $0) }
    }

    /// What the Mac can pick up from here.
    private func handoffTarget(_ selected: ProviderUsage?) -> HandoffTarget? {
        guard let selected, !store.isDemo, !store.showOnboarding, store.selectedTab == .dashboard else { return nil }
        return HandoffTarget(providerKey: selected.identityKey, windowID: detail?.windowID)
    }

    private var content: some View {
        let providers = store.visibleProviders
        let selected = providers.first { $0.identityKey == selectedKey } ?? providers.first
        return ScrollView {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                page(providers: providers, selected: selected, now: context.date)
            }
        }
        // A new page starts at the top: this gives each provider its own scroll view, as
        // `.id` would, and measures the iPhone Duo's fold across it.
        .measuringFoldColumns($foldGeometry, page: selected?.identityKey)
        .background(Brand.ground)
        .refreshable { await store.refresh() }
        // Above the tab bar on an ordinary iPhone, in the system's side bar on the iPhone Duo.
        .providerSwitcher(providers: store.snapshot != nil ? providers : [],
                          selection: selected?.identityKey ?? "") { key in
            selectedKey = key
        }
        .userActivity(HandoffTarget.activityType, element: handoffTarget(selected)) { $0.fill($1) }
    }

    /// The page, in one column, or in two beside the iPhone Duo's fold while it's half-open.
    private func page(providers: [ProviderUsage], selected: ProviderUsage?, now: Date) -> some View {
        FoldColumns(geometry: $foldGeometry) {
            VStack(alignment: .leading, spacing: 24) {
                sections(providers: providers, selected: selected, now: now, splitsAtFold: false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } columns: {
            sections(providers: providers, selected: selected, now: now, splitsAtFold: true)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 24)
    }

    @ViewBuilder
    private func sections(providers: [ProviderUsage], selected: ProviderUsage?, now: Date,
                          splitsAtFold: Bool) -> some View {
        header(selected: selected, providers: providers, now: now)
        if store.isDemo {
            sampleLine
        }
        if store.snapshot != nil, store.lastError != nil, !store.isDemo {
            OfflineNote(snapshotDate: store.snapshot?.generatedAt, now: now, isRejected: store.isRejectedEverywhere)
        }
        if let snapshot = store.snapshot {
            if let notice = nextLimit(in: providers, now: now) {
                NextLimitNotice(notice: notice) {
                    detail = WindowDetail(providerKey: notice.providerKey, windowID: notice.windowID)
                }
            }
            if let selected {
                ProviderPage(
                    provider: selected,
                    now: now,
                    mode: store.settings.barMode,
                    freshness: store.freshness(for: selected, now: now),
                    onSelectWindow: { window in
                        detail = WindowDetail(providerKey: selected.identityKey, windowID: window.id)
                    },
                    onCosts: { costs = CostSelection(providerKey: selected.identityKey) },
                    splitsAtFold: splitsAtFold
                )
            } else {
                NoProvidersView(allOff: store.addedProviders.isEmpty)
            }
            footer(snapshot, now: now)
        } else if store.settings.enabledProviders.isEmpty {
            NoProvidersView(allOff: true)
        } else if let error = store.lastError {
            UnreachableNote(message: error, isRejected: store.isRejectedEverywhere)
            if store.canStartDemo {
                Button("Try with sample data") { store.startDemo() }
                    .buttonStyle(PlainActionStyle())
                    .underline()
            }
        } else {
            HStack(spacing: 12) {
                ProgressView()
                Text("Connecting to your companion…")
                    .brandFont(.body)
                    .foregroundStyle(Brand.inkSecondary)
            }
            .padding(.top, 24)
        }
    }

    // MARK: Header

    private func header(selected: ProviderUsage?, providers: [ProviderUsage], now: Date) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Meterkat")
                    .brandFont(.title)
                    .foregroundStyle(Brand.ink)
                    .accessibilityAddTraits(.isHeader)
                if let selected {
                    providerHeading(selected, providers: providers, now: now)
                }
            }
            Spacer(minLength: 8)
            refreshButton
        }
    }

    @ScaledMetric(relativeTo: .title3) private var headingLogoSize: CGFloat = 18

    private func providerHeading(_ provider: ProviderUsage, providers: [ProviderUsage], now: Date) -> some View {
        let several = providers.filter { $0.id == provider.id }.count > 1
        let freshness = store.freshness(for: provider, now: now)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                ProviderLogo(providerID: provider.id)
                    .frame(width: headingLogoSize, height: headingLogoSize)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
                    .accessibilityHidden(true)
                Text(provider.name)
                    .brandFont(.section)
                    .foregroundStyle(Brand.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let meta = Self.meta(for: provider, showsAccount: several, freshness: provider.isOK ? freshness.text : nil) {
                MetaText(meta)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// "Max 20x · sample.user@example.com · Untested · Updated 2 min ago".
    static func meta(for provider: ProviderUsage, showsAccount: Bool, freshness: String?) -> String? {
        var parts: [String] = []
        if let plan = provider.planLabel, !provider.name.localizedCaseInsensitiveContains(plan) { parts.append(plan) }
        if showsAccount, let account = provider.account { parts.append(account) }
        if provider.isUntested { parts.append("Untested") }
        if let freshness { parts.append(freshness) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var refreshButton: some View {
        Group {
            if store.isLoading {
                ProgressView()
                    .accessibilityLabel("Refreshing")
            } else {
                Button {
                    Task { await store.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Brand.ink)
                }
                .accessibilityLabel("Refresh")
            }
        }
        .frame(width: 44, height: 44)
    }

    /// The made-up numbers are labelled in words, on every screen that shows them.
    private var sampleLine: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Sample data. Pair a computer to see yours.")
                .brandFont(.body)
                .foregroundStyle(Brand.ink)
                .fixedSize(horizontal: false, vertical: true)
            Button("Exit sample data") { store.endDemo() }
                .buttonStyle(PlainActionStyle())
                .underline()
        }
    }

    // MARK: Next limit

    /// The visible window projected to run out soonest, across every shown provider.
    private func nextLimit(in providers: [ProviderUsage], now: Date) -> NextLimit? {
        struct Key { var provider: ProviderUsage; var window: UsageWindow }
        var items: [(id: Key, projection: UsageProjection?)] = []
        for provider in providers where provider.isOK {
            for window in provider.windows {
                let series = store.history?.series(provider: provider.identityKey, window: window.id)
                let projection = UsageProjection.resolve(window: window, samples: series?.samples ?? [],
                                                         data: series?.prediction, now: now)
                items.append((Key(provider: provider, window: window), projection))
            }
        }
        guard let best = UsageProjection.earliestRunOut(items) else { return nil }
        let title = best.id.window.displayTitle(providerID: best.id.provider.id)
        let named = "\(best.id.provider.name) \(UsageGraphText.spokenWindowName(title))"
        guard let lines = best.projection.bannerLines(title: named, windowSeconds: best.id.window.windowSeconds)
        else { return nil }
        return NextLimit(providerKey: best.id.provider.identityKey, windowID: best.id.window.id,
                         headline: lines.headline, detail: lines.detail)
    }

    // MARK: Footer

    /// Where the numbers came from and how old they are.
    @ViewBuilder
    private func footer(_ snapshot: UsageSnapshot, now: Date) -> some View {
        if !store.isDemo {
            VStack(alignment: .leading, spacing: 4) {
                if store.isShowingCachedData {
                    Text("Cached · \(Freshness.age(since: snapshot.generatedAt, now: now))")
                        .brandFont(.meta)
                        .foregroundStyle(Brand.inkSecondary)
                } else {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Brand.amber)
                            .frame(width: 8, height: 8)
                            .accessibilityHidden(true)
                        Text("Connected")
                    }
                    .brandFont(.meta)
                    .foregroundStyle(Brand.ink)
                    .accessibilityElement(children: .combine)
                }
                MetaText(sourceText(snapshot))
            }
            .foldColumnBreak()
        }
    }

    private func sourceText(_ snapshot: UsageSnapshot) -> String {
        let age = snapshot.generatedAt.formatted(.relative(presentation: .named))
        if store.clients.count > 1 {
            return "Updated \(age) from \(store.clients.count) clients"
        }
        var text = "Updated \(age) from \(snapshot.host ?? "companion")"
        if let route = store.route { text += " via \(route.kind.label)" }
        return text
    }
}

/// Identifies the window shown in `WindowDetailSheet`. The sheet looks the
/// window up in the store so it stays current across refreshes.
struct WindowDetail: Identifiable, Hashable {
    var providerKey: String
    var windowID: String

    var id: String { "\(providerKey)|\(windowID)" }
}

// MARK: - Next-limit notice

/// The window that will run out first, ready to open its detail sheet.
struct NextLimit: Equatable {
    var providerKey: String
    var windowID: String
    /// "Claude weekly limit runs out Wed, 6 PM"
    var headline: String
    /// "27 hr before it resets. Slow to ~11 pts a day to make it."
    var detail: String
}

/// The amber block that names the window running out first: ink text on
/// amber, a 12 pt corner, no stripe. A tap opens that window's detail.
struct NextLimitNotice: View {
    let notice: NextLimit
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .brandFont(.label)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(notice.headline).brandFont(.label)
                    Text(notice.detail).brandFont(.meta)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .imageScale(.small)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Brand.onAmber)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Brand.amber, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(GraphButtonStyle())
        .accessibilityHint("Opens the details")
    }
}

// MARK: - States

/// The companion can't be reached or no longer accepts this iPhone, but the last numbers are still shown.
private struct OfflineNote: View {
    let snapshotDate: Date?
    let now: Date
    let isRejected: Bool

    private var saved: String {
        let numbers = snapshotDate.map { "Showing the numbers saved \(Freshness.age(since: $0, now: now))." }
            ?? "Showing the last saved numbers."
        return isRejected ? "Pair it again in Settings. \(numbers)" : numbers
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "bolt.horizontal.circle")
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(isRejected ? "The companion no longer accepts this iPhone" : "Can't reach the companion")
                    .brandFont(.label)
                Text(saved)
                    .brandFont(.meta)
                    .foregroundStyle(Brand.inkSecondary)
            }
        }
        .foregroundStyle(Brand.ink)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

/// Nothing has loaded yet and the companion didn't answer: words, never a zero.
private struct UnreachableNote: View {
    let message: String
    let isRejected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "bolt.horizontal.circle")
                    .accessibilityHidden(true)
                Text(isRejected ? "The companion no longer accepts this iPhone" : "Can't reach the companion")
                    .brandFont(.label)
            }
            Text(message)
                .brandFont(.body)
                .foregroundStyle(Brand.ink)
                .fixedSize(horizontal: false, vertical: true)
            MetaText(isRejected ? "Pair it again in Settings." : "Pull down to try again, or check the addresses in Settings.")
        }
        .foregroundStyle(Brand.ink)
        .accessibilityElement(children: .combine)
    }
}

/// Shown when there's nothing to list because providers are turned off.
struct NoProvidersView: View {
    @EnvironmentObject private var store: UsageStore
    /// Every provider is off, rather than none of the enabled ones being reported.
    let allOff: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(allOff ? "No providers added" : "No providers to show")
                .brandFont(.section)
                .foregroundStyle(Brand.ink)
                .accessibilityAddTraits(.isHeader)
            Text(allOff
                 ? "Add one with the plus in Settings, under Providers."
                 : "The companion isn't reporting any of the providers turned on here. Check Providers and alerts in Settings.")
                .brandFont(.body)
                .foregroundStyle(Brand.ink)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Settings") { store.selectedTab = .settings }
                .buttonStyle(PlainActionStyle())
                .underline()
        }
    }
}

/// The Usage tab before anything is paired.
struct NotPairedView: View {
    @EnvironmentObject private var store: UsageStore
    @State private var showScanner = false
    @State private var scannedLink: CompanionConfig?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("Meterkat")
                    .brandFont(.title)
                    .foregroundStyle(Brand.ink)
                    .accessibilityAddTraits(.isHeader)
                GaugeMark()
                    .frame(width: 128, height: 128)
                    .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 12) {
                    // A clear heading under the hero: the spec's sheet title size, which
                    // 1f.14 gives empty states.
                    Text("Pair your computer")
                        .brandFont(.title)
                        .brandContext(.phoneSheet)
                        .foregroundStyle(Brand.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("Meterkat reads your Claude, ChatGPT, Copilot, Gemini, Cursor and other AI plan limits from a small companion running on your Mac or Linux machine.")
                        .brandFont(.body)
                        .foregroundStyle(Brand.ink)
                    Text("On a Mac, open the Meterkat menu bar app to show its pairing QR code. On Linux, run `meterkat pair`. You can also enter the addresses and token in Settings.")
                        .brandFont(.body)
                        .foregroundStyle(Brand.inkSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                GetCompanion("Don't have it yet? Open this page on your computer:")
            }
            .frame(maxWidth: DuoColumn.width, alignment: .leading)
            .fittingBesideFold(maxWidth: DuoColumn.width)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .pinnedPrimaryAction("Scan pairing code", action: { showScanner = true }) {
            VStack(spacing: 0) {
                if store.canStartDemo {
                    Button("Try with sample data") { store.startDemo() }
                        .buttonStyle(PlainActionStyle())
                }
                Button("Open setup guide") { store.showOnboarding = true }
                    .buttonStyle(PlainActionStyle())
            }
        }
        // Pair once the scanner has closed: an alert can't open over a closing sheet.
        .sheet(isPresented: $showScanner, onDismiss: {
            guard let link = scannedLink else { return }
            scannedLink = nil
            store.acceptPairing(link)
        }) {
            QRScannerSheet { scannedLink = $0 }
        }
    }
}
