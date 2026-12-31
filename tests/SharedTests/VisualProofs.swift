import SwiftUI
import WidgetKit
import XCTest

/// Draws the widget layouts, the Watch screens and the complications to PNGs
/// for visual review. Skipped unless `TEST_RUNNER_METERKAT_PROOF_DIR` names a
/// folder: `TEST_RUNNER_METERKAT_PROOF_DIR=/tmp/proofs xcodebuild test -scheme
/// SharedTests -destination 'platform=macOS' -only-testing SharedTests/VisualProofs`.
/// Nothing here asserts a pixel; it only has to draw.
@MainActor
final class VisualProofs: XCTestCase {
    private var directory: URL!
    private let now = referenceNow

    override func setUpWithError() throws {
        guard let path = ProcessInfo.processInfo.environment["METERKAT_PROOF_DIR"], !path.isEmpty else {
            throw XCTSkip("Set TEST_RUNNER_METERKAT_PROOF_DIR to draw the proofs")
        }
        directory = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        Brand.registerFonts()
    }

    // MARK: - Drawing

    private enum Look: String, CaseIterable {
        case light, dark
        /// The Home Screen's accented mode: system colours on a tinted wallpaper.
        case accented
        /// The Lock Screen: white on the wallpaper.
        case vibrant
    }

    private func png<V: View>(_ view: V, size: CGSize, name: String, scale: CGFloat = 3) throws {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        renderer.scale = scale
        renderer.proposedSize = ProposedViewSize(size)
        guard let image = renderer.cgImage else { return XCTFail("Couldn't draw \(name)") }
        let rep = NSBitmapImageRep(cgImage: image)
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let url = directory.appendingPathComponent("\(name).png")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    /// Draws through a real (offscreen) window, which `ImageRenderer` can't do for
    /// scroll views and navigation links.
    private func nativePNG<V: View>(_ view: V, size: CGSize, name: String, scale: CGFloat = 3) async throws {
        let appearance = NSAppearance(named: .darkAqua)
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        hosting.appearance = appearance
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = hosting
        hosting.frame = NSRect(origin: .zero, size: size)
        window.orderBack(nil)
        try await Task.sleep(for: .milliseconds(500))
        hosting.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        window.orderOut(nil)
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let url = directory.appendingPathComponent("\(name).png")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    private var wallpaper: some View {
        LinearGradient(colors: [Color(red: 0.16, green: 0.22, blue: 0.40), Color(red: 0.45, green: 0.26, blue: 0.42)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// A Home Screen widget on its background, as the system draws it: the
    /// brand ground in full colour, the wallpaper in accented mode.
    private func home<V: View>(_ content: V, family: WidgetLayoutFamily, look: Look, size: CGSize? = nil,
                               typeSize: DynamicTypeSize = .large) -> some View {
        let size = size ?? family.size
        let mode: WidgetRenderingMode = look == .accented ? .accented : .fullColor
        return ZStack {
            Color(white: look == .dark ? 0.04 : 0.80)
            content
                .padding(16)
                .frame(width: size.width, height: size.height)
                .background {
                    if look == .accented {
                        wallpaper.overlay(Color.black.opacity(0.25))
                    } else {
                        Brand.ground
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .frame(width: size.width + 24, height: size.height + 24)
        .environment(\.colorScheme, look == .light ? .light : .dark)
        .environment(\.widgetRenderingMode, mode)
        .environment(\.dynamicTypeSize, typeSize)
    }

    private func accessory<V: View>(_ content: V, family: WidgetLayoutFamily) -> some View {
        ZStack {
            wallpaper
            content
                .frame(width: family.size.width, height: family.size.height)
                .background(family == .accessoryInline ? AnyView(Color.clear) : AnyView(Color.white.opacity(0.12)))
                .clipShape(RoundedRectangle(cornerRadius: family == .accessoryCircular ? 36 : 14, style: .continuous))
        }
        .frame(width: family.size.width + 24, height: family.size.height + 24)
        .environment(\.colorScheme, .dark)
        .environment(\.widgetRenderingMode, .vibrant)
        .foregroundStyle(.white)
    }

    // MARK: - Data

    private var snapshot: UsageSnapshot { WidgetSampleData.snapshot(now: now) }
    private func settings(_ mode: BarMode = .used) -> UsageSettings {
        var settings = UsageSettings()
        settings.barMode = mode
        return settings
    }

    private func only(_ ids: [String]) -> UsageSnapshot {
        var snap = snapshot
        snap.providers = snap.providers.filter { ids.contains($0.id) }
        return snap
    }

    private func single(_ family: WidgetLayoutFamily, _ provider: ProviderID = .claude, slot: WindowSlot = .fiveHour,
                        snapshot: UsageSnapshot? = nil, mode: BarMode = .used, stale: Bool = false,
                        paired: Bool = true) -> some View {
        SingleLimitWidgetLayout(family: family, snapshot: snapshot ?? self.snapshot, provider: provider, slot: slot,
                                date: now, settings: settings(mode), isStale: stale, isPaired: paired)
    }

    private func limits(_ family: WidgetLayoutFamily, _ provider: ProviderID = .claude, snapshot: UsageSnapshot? = nil,
                        mode: BarMode = .used, stale: Bool = false) -> some View {
        ProviderLimitsWidgetLayout(family: family, snapshot: snapshot ?? self.snapshot, provider: provider, date: now,
                                   settings: settings(mode), isStale: stale)
    }

    private func overview(_ snapshot: UsageSnapshot? = nil, mode: BarMode = .used, stale: Bool = false) -> some View {
        OverviewWidgetLayout(snapshot: snapshot ?? self.snapshot, date: now, settings: settings(mode), isStale: stale)
    }

    private func allLimits(_ snapshot: UsageSnapshot? = nil, mode: BarMode = .used, stale: Bool = false,
                           tall: Bool = false) -> some View {
        AllLimitsWidgetLayout(snapshot: snapshot ?? self.snapshot, date: now, settings: settings(mode), isStale: stale,
                              isTall: tall)
    }

    /// All 14 providers, the ones the sample leaves out with Claude's limits.
    private var everyProvider: UsageSnapshot {
        var snap = snapshot
        for id in ProviderID.allCases where snap.provider(id) == nil {
            var copy = snap.providers[0]
            copy.id = id.rawValue
            copy.name = id.displayName
            snap.providers.append(copy)
        }
        return snap
    }

    /// A snapshot a quarter hour old, as a cached reading.
    private var cached: UsageSnapshot {
        var snap = snapshot
        snap.generatedAt = now.addingTimeInterval(-12 * 60)
        for i in snap.providers.indices { snap.providers[i].fetchedAt = snap.generatedAt }
        return snap
    }

    /// Fresh, except Gemini: its sign-in expired three days ago.
    private var geminiExpired: UsageSnapshot {
        var snap = snapshot
        for i in snap.providers.indices where snap.providers[i].id == "gemini" {
            snap.providers[i].stale = true
            snap.providers[i].fetchedAt = now.addingTimeInterval(-3 * 86_400)
        }
        return snap
    }

    /// Two ChatGPT accounts and three Claude ones, with an email too long for a widget row and a key's name.
    private var severalAccounts: UsageSnapshot {
        var snap = snapshot
        func add(_ id: ProviderID, _ names: [String], _ percents: [Double]) {
            guard let at = snap.providers.firstIndex(where: { $0.id == id.rawValue }) else { return }
            let first = snap.providers[at]
            let copies = zip(names, percents).map { name, percent in
                var copy = first
                copy.account = name
                for i in copy.windows.indices { copy.windows[i].percent = min(percent + Double(i) * 7, 100) }
                return copy
            }
            snap.providers.replaceSubrange(at...at, with: copies)
        }
        add(.openai, ["sam@example.com", "sam.rivera.design@example.org"], [39, 94])
        add(.claude, ["sam@example.com", "studio@example.com", "work"], [12, 58, 81])
        return UsageSettings().displayed(snap)
    }

    func testSeveralAccounts() throws {
        for look in [Look.light, .dark] {
            func draw<V: View>(_ name: String, _ family: WidgetLayoutFamily, _ view: V, size: CGSize? = nil) throws {
                let size = size ?? family.size
                try png(home(view, family: family, look: look, size: size),
                        size: CGSize(width: size.width + 24, height: size.height + 24),
                        name: "accounts/\(name)-\(look.rawValue)")
            }
            let two = { var s = self.severalAccounts; s.providers.removeAll { !["openai", "copilot"].contains($0.id) }; return s }()
            try draw("overview", .medium, overview(severalAccounts))
            try draw("overview-one-provider", .medium, overview(two))
            try draw("all-limits", .large, allLimits(severalAccounts))
            try draw("all-limits-two-providers", .large, allLimits(two))
            try draw("all-limits-tall", .large, allLimits(severalAccounts, tall: true),
                     size: CGSize(width: WidgetLayoutFamily.large.size.width, height: WidgetLayoutFamily.large.size.height + 212))
            try draw("usage-limit", .small, single(.small, .openai, snapshot: severalAccounts))
            try draw("provider-limits", .small, limits(.small, .openai, snapshot: severalAccounts))
        }
    }

    private var overLimit: UsageSnapshot {
        var snap = snapshot
        snap.providers[0].windows[0].percent = 112
        return snap
    }

    // MARK: - Widgets

    func testHomeWidgets() throws {
        for look in [Look.light, .dark, .accented] {
            let l = look.rawValue
            func draw<V: View>(_ name: String, _ family: WidgetLayoutFamily, _ view: V, size: CGSize? = nil,
                               typeSize: DynamicTypeSize = .large) throws {
                try png(home(view, family: family, look: look, size: size, typeSize: typeSize),
                        size: CGSize(width: (size ?? family.size).width + 24, height: (size ?? family.size).height + 24),
                        name: "widgets/\(name)-\(l)")
            }
            try draw("small-usage-limit-claude-5h", .small, single(.small))
            try draw("small-usage-limit-openai-weekly", .small, single(.small, .openai, slot: .weekly))
            try draw("small-usage-limit-remaining", .small, single(.small, mode: .remaining))
            try draw("small-usage-limit-cached", .small, single(.small, snapshot: cached, stale: true))
            try draw("small-usage-limit-over-100", .small, single(.small, snapshot: overLimit))
            try draw("small-usage-limit-gemini-daily", .small, single(.small, .gemini, slot: .daily))
            try draw("small-usage-limit-not-on-plan", .small, single(.small, .copilot, slot: .fiveHour, snapshot: only(["claude"])))
            try draw("small-usage-limit-not-paired", .small, single(.small, paired: false))
            try draw("small-provider-limits-claude", .small, limits(.small))
            try draw("small-provider-limits-gemini", .small, limits(.small, .gemini))
            try draw("small-provider-limits-copilot", .small, limits(.small, .copilot))
            try draw("small-provider-limits-cached", .small, limits(.small, snapshot: cached, stale: true))
            try draw("small-provider-limits-remaining", .small, limits(.small, .opencode, mode: .remaining))
            try draw("medium-usage-overview", .medium, overview())
            try draw("medium-usage-overview-remaining", .medium, overview(mode: .remaining))
            try draw("medium-usage-overview-two", .medium, overview(only(["claude", "openai"])))
            try draw("medium-usage-overview-one", .medium, overview(only(["claude"])))
            try draw("medium-usage-overview-cached", .medium, overview(cached, stale: true))
            try draw("large-all-limits", .large, allLimits())
            try draw("large-all-limits-remaining", .large, allLimits(mode: .remaining))
            try draw("large-all-limits-three", .large, allLimits(only(["claude", "openai", "opencode"])))
            try draw("large-all-limits-four", .large, allLimits(only(["claude", "openai", "opencode", "gemini"])))
            try draw("large-all-limits-cached", .large, allLimits(cached, stale: true))
            try draw("large-all-limits-one-expired", .large, allLimits(geminiExpired))
            try draw("medium-usage-overview-one-expired-offline", .medium, overview(geminiExpired, stale: true))
            try draw("medium-usage-overview-one-expired", .medium, overview(geminiExpired))
            try draw("small-provider-limits-other-expired", .small, limits(.small, snapshot: geminiExpired))
            try draw("large-all-limits-one", .large, allLimits(only(["claude"])))
            // The extra-large portrait size: a large widget with two more rows of icons.
            let tall = CGSize(width: WidgetLayoutFamily.large.size.width, height: WidgetLayoutFamily.large.size.height + 212)
            try draw("extra-large-all-limits", .large, allLimits(tall: true), size: tall)
            try draw("extra-large-all-limits-cached", .large, allLimits(cached, stale: true, tall: true), size: tall)
            try draw("extra-large-all-limits-every-provider", .large, allLimits(everyProvider, tall: true), size: tall)
            try draw("extra-large-all-limits-three", .large, allLimits(only(["claude", "openai", "opencode"]), tall: true), size: tall)
        }
    }

    /// The largest text the widgets allow (xLarge). macOS ignores the text size when it draws these,
    /// so they look like the normal ones: check clipping at xLarge on an iOS simulator.
    /// Five limits, the last one used up: the small widget shows it and counts another.
    func testAFullLimitShowsOnTheSmallWidget() throws {
        var full = snapshot
        full.providers[0].windows += [
            UsageWindow(id: "weekly_opus", kind: "model", label: "Opus", percent: 31,
                        resetsAt: now.addingTimeInterval(3 * 86_400), windowSeconds: 604_800),
            UsageWindow(id: "monthly", kind: "monthly", label: "Monthly", percent: 100,
                        resetsAt: now.addingTimeInterval(12 * 86_400), windowSeconds: 2_592_000)
        ]
        for look in [Look.light, .dark] {
            try png(home(limits(.small, snapshot: full), family: .small, look: look),
                    size: CGSize(width: 182, height: 182), name: "full-limit-small-\(look.rawValue)")
        }
    }

    func testHomeWidgetsAtLargestText() throws {
        for look in [Look.light, .dark] {
            let l = look.rawValue
            func draw<V: View>(_ name: String, _ family: WidgetLayoutFamily, _ view: V) throws {
                try png(home(view, family: family, look: look, typeSize: .xLarge),
                        size: CGSize(width: family.size.width + 24, height: family.size.height + 24),
                        name: "widgets-xlarge/\(name)-\(l)")
            }
            try draw("small-usage-limit", .small, single(.small, snapshot: cached, stale: true))
            try draw("small-provider-limits-claude", .small, limits(.small))
            try draw("small-provider-limits-gemini", .small, limits(.small, .gemini, snapshot: cached, stale: true))
            try draw("medium-usage-overview", .medium, overview())
            try draw("medium-usage-overview-cached", .medium, overview(cached, stale: true))
            try draw("large-all-limits", .large, allLimits())
            try draw("large-all-limits-three", .large, allLimits(only(["claude", "openai", "opencode"])))
        }
    }

    /// The Mac's own widget sizes: the same layouts on the desktop.
    func testMacWidgets() throws {
        let small = CGSize(width: 170, height: 170), medium = CGSize(width: 364, height: 170),
            large = CGSize(width: 364, height: 382)
        for look in [Look.light, .dark] {
            let l = look.rawValue
            func draw<V: View>(_ name: String, _ family: WidgetLayoutFamily, _ size: CGSize, _ view: V) throws {
                try png(home(view, family: family, look: look, size: size),
                        size: CGSize(width: size.width + 24, height: size.height + 24), name: "widgets-mac/\(name)-\(l)")
            }
            try draw("small-usage-limit", .small, small, single(.small))
            try draw("small-provider-limits", .small, small, limits(.small))
            try draw("medium-usage-overview", .medium, medium, overview())
            try draw("large-all-limits", .large, large, allLimits())
        }
    }

    func testAccessoryWidgets() throws {
        func draw<V: View>(_ name: String, _ family: WidgetLayoutFamily, _ view: V) throws {
            try png(accessory(view, family: family),
                    size: CGSize(width: family.size.width + 24, height: family.size.height + 24),
                    name: "widgets-lockscreen/\(name)")
        }
        try draw("rectangular-usage-limit", .accessoryRectangular, single(.accessoryRectangular))
        try draw("rectangular-usage-limit-weekly", .accessoryRectangular, single(.accessoryRectangular, slot: .weekly))
        try draw("rectangular-usage-limit-cached", .accessoryRectangular, single(.accessoryRectangular, snapshot: cached, stale: true))
        try draw("rectangular-usage-limit-remaining", .accessoryRectangular, single(.accessoryRectangular, mode: .remaining))
        try draw("rectangular-provider-limits-claude", .accessoryRectangular, limits(.accessoryRectangular))
        try draw("rectangular-provider-limits-gemini", .accessoryRectangular, limits(.accessoryRectangular, .gemini))
        try draw("rectangular-provider-limits-cached", .accessoryRectangular, limits(.accessoryRectangular, snapshot: cached, stale: true))
        try draw("rectangular-provider-limits-copilot", .accessoryRectangular, limits(.accessoryRectangular, .copilot))
        try draw("circular-claude-5h", .accessoryCircular, single(.accessoryCircular))
        try draw("circular-openai-weekly", .accessoryCircular, single(.accessoryCircular, .openai, slot: .weekly))
        try draw("circular-remaining", .accessoryCircular, single(.accessoryCircular, mode: .remaining))
        try draw("circular-cached", .accessoryCircular, single(.accessoryCircular, snapshot: cached, stale: true))
        try draw("inline-cached", .accessoryInline, single(.accessoryInline, snapshot: cached, stale: true))
        try draw("inline-claude-5h", .accessoryInline, single(.accessoryInline))
        try draw("inline-remaining", .accessoryInline, single(.accessoryInline, mode: .remaining))
    }

    // MARK: - Watch app

    /// About as the watch draws it: no tip row, the drawn gauge tile.
    private var proofAbout: AboutView {
        AboutView(versionText: "Version 2.7.0 (build 12)", usesBundleIcon: false)
    }

    private var watchUsage: WatchUsage { WatchUsage(snapshot: snapshot, now: now) }
    private var watchSample: WatchUsage { WatchUsage(snapshot: snapshot, isSample: true, now: now) }
    /// Three Claude accounts, the second with the longest name.
    private var watchAccounts: WatchUsage {
        var full = snapshot
        let claude = full.providers[0]
        let more = ["sam@example.com", "second.account@example.com", "~/.claude-work"].enumerated().map { index, name in
            var usage = claude
            usage.account = name
            usage.windows = usage.windows.map { var window = $0; window.percent = [12, 88, 54][index]; return window }
            return usage
        }
        full.providers.replaceSubrange(0...0, with: more)
        var usage = WatchUsage(snapshot: full, now: now)
        usage.updatedAt = now.addingTimeInterval(-4 * 60)
        return usage
    }
    private var watchOld: WatchUsage {
        var usage = watchUsage
        usage.updatedAt = now.addingTimeInterval(-4 * 3600)
        return usage
    }
    private var watchRecent: WatchUsage {
        var usage = watchUsage
        usage.updatedAt = now.addingTimeInterval(-4 * 60)
        return usage
    }

    /// A Watch screen under the system's top bar (the title or Back, and the time),
    /// which the app's own content sits below.
    private func watch<V: View>(_ view: V, size: CGSize, typeSize: DynamicTypeSize = .large,
                                bar: String = "Meterkat", back: Bool = false) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(back ? "‹ \(bar)" : bar)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Text("9:50")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .frame(height: 38)
            NavigationStack { view }
        }
        .brandContext(.watch)
        .environment(\.colorScheme, .dark)
        .environment(\.dynamicTypeSize, typeSize)
        .frame(width: size.width, height: size.height, alignment: .top)
        .background(Brand.ground)
        .clipShape(RoundedRectangle(cornerRadius: 38, style: .continuous))
        .padding(8)
        .background(Color.black)
    }

    func testWatchApp() async throws {
        let sizes = [("42mm", CGSize(width: 187, height: 223)), ("46mm", CGSize(width: 208, height: 248))]
        for (label, size) in sizes {
            let frame = CGSize(width: size.width + 16, height: size.height + 16)
            func draw<V: View>(_ name: String, _ view: V, typeSize: DynamicTypeSize = .large, bar: String = "Meterkat",
                               back: Bool = false) async throws {
                try await nativePNG(watch(view, size: size, typeSize: typeSize, bar: bar, back: back), size: frame, name: "watch/\(label)-\(name)")
            }
            let provider = watchRecent.providers[0]
            try await draw("home", WatchHomeContent(usage: watchRecent, now: now))
            try await draw("home-sample", WatchHomeContent(usage: watchSample, now: now))
            try await draw("home-old", WatchHomeContent(usage: watchOld, now: now))
            try await draw("home-empty", WatchHomeContent(usage: nil, now: now))
            let several = watchAccounts
            let second = several.providers[1]
            try await draw("home-accounts", WatchHomeContent(usage: several, now: now))
            try await draw("detail-accounts", WatchProviderDetail(provider: second, now: now), bar: "Usage", back: true)
            try await draw("detail", WatchProviderDetail(provider: provider, now: now), back: true)
            try await draw("detail-sample", WatchProviderDetail(provider: provider, isSample: true, now: now), back: true)
            try await draw("about", proofAbout, back: true)
            try await draw("home-largest-text", WatchHomeContent(usage: watchRecent, now: now), typeSize: .accessibility3)
        }
        // Scrolled views: the rest of the home list and of the detail.
        let size = CGSize(width: 187, height: 520)
        try await nativePNG(watch(WatchHomeContent(usage: watchRecent, now: now), size: size),
                size: CGSize(width: size.width + 16, height: size.height + 16), name: "watch/42mm-home-full")
        try await nativePNG(watch(WatchHomeContent(usage: watchAccounts, now: now), size: size),
                size: CGSize(width: size.width + 16, height: size.height + 16), name: "watch/42mm-home-accounts-full")
        try await nativePNG(watch(WatchProviderDetail(provider: watchRecent.providers[0], now: now), size: size, back: true),
                size: CGSize(width: size.width + 16, height: size.height + 16), name: "watch/42mm-detail-full")
        try await nativePNG(watch(proofAbout, size: CGSize(width: 187, height: 700), back: true),
                size: CGSize(width: 203, height: 716), name: "watch/42mm-about-full")
    }

    // MARK: - Complications

    private func entry(_ choice: WatchLimitChoice = .mostUsed, sample: Bool = false, old: Bool = false,
                       usage: WatchUsage? = nil, emptyAfterSync: Bool = false) -> WatchLimitEntry {
        var payload = usage ?? (sample ? watchSample : watchUsage)
        if old { payload.updatedAt = now.addingTimeInterval(-4 * 3600) }
        return WatchLimitEntry(date: now, usage: payload, choice: choice)
    }

    private func face<V: View>(_ content: V, size: CGSize, tinted: Bool = false, dim: Bool = false) -> some View {
        ZStack {
            Color.black
            content
                .frame(width: size.width, height: size.height)
                .foregroundStyle(tinted ? Color(red: 0.55, green: 0.85, blue: 1) : .white)
                .opacity(dim ? 0.6 : 1)
        }
        .environment(\.colorScheme, .dark)
        .environment(\.widgetRenderingMode, tinted ? .accented : .fullColor)
    }

    func testComplications() throws {
        let sizes: [(String, CGSize)] = [("circular", CGSize(width: 50, height: 50)),
                                         ("corner", CGSize(width: 44, height: 44)),
                                         ("rectangular", CGSize(width: 160, height: 72)),
                                         ("inline", CGSize(width: 190, height: 22))]
        let claude = WatchLimitChoice(provider: .claude, slot: .fiveHour)
        let gemini = WatchLimitChoice(provider: .gemini, slot: nil)
        let scenarios: [(String, WatchLimitEntry)] = [
            ("most-used", entry()), ("claude-5h", entry(claude)), ("gemini", entry(gemini)),
            ("sample", entry(sample: true)), ("old", entry(old: true)),
            ("not-synced", WatchLimitEntry(date: now, usage: nil, choice: .mostUsed)),
            ("no-data", entry(WatchLimitChoice(provider: .kimi, slot: nil))),
            ("account", entry(claude, usage: watchAccounts)),
            ("account-gone", entry(WatchLimitChoice(provider: .claude, slot: nil, account: "old.login@example.com"), usage: watchAccounts))
        ]
        for (scenario, entry) in scenarios {
            for (family, size) in sizes {
                let view: AnyView
                switch family {
                case "circular": view = AnyView(WatchCircularView(entry: entry))
                case "corner": view = AnyView(WatchCornerView(entry: entry))
                case "rectangular": view = AnyView(WatchRectangularView(entry: entry))
                default: view = AnyView(WatchInlineView(entry: entry))
                }
                let padded = CGSize(width: size.width + 16, height: size.height + 16)
                try png(face(view, size: padded), size: padded, name: "complications/\(family)-\(scenario)", scale: 4)
                if scenario == "most-used" {
                    try png(face(view, size: padded, tinted: true), size: padded,
                            name: "complications/\(family)-\(scenario)-tinted", scale: 4)
                }
            }
        }
    }

    // MARK: - Contact sheets

    /// Lays the PNGs in `folder` whose names contain `filter` out in one sheet, light and dark
    /// side by side, so a family can be reviewed at a glance. Runs last (tests run in name order).
    private func sheet(_ name: String, folder: String, filters: [String] = [], columns: Int, scale: CGFloat = 3,
                       background: Color = Color(white: 0.5)) throws {
        let folderURL = directory.appendingPathComponent(folder)
        let files = try FileManager.default.contentsOfDirectory(atPath: folderURL.path)
            .filter { file in file.hasSuffix(".png") && filters.allSatisfy { file.contains($0) } }.sorted()
        let images: [(String, NSImage)] = files.compactMap { file in
            NSImage(contentsOf: folderURL.appendingPathComponent(file)).map { (file, $0) }
        }
        guard !images.isEmpty else { return }
        let cell = images.map { $0.1.size.width / scale }.max() ?? 100
        let rows = stride(from: 0, to: images.count, by: columns).map { Array(images[$0..<min($0 + columns, images.count)]) }
        let view = VStack(alignment: .leading, spacing: 10) {
            ForEach(rows.indices, id: \.self) { row in
                HStack(alignment: .top, spacing: 10) {
                    ForEach(rows[row].indices, id: \.self) { column in
                        let item = rows[row][column]
                        VStack(alignment: .leading, spacing: 3) {
                            Image(nsImage: item.1)
                                .resizable()
                                .frame(width: item.1.size.width / scale, height: item.1.size.height / scale)
                            Text(item.0.replacingOccurrences(of: ".png", with: ""))
                                .font(.system(size: 9))
                                .foregroundStyle(.white)
                                .frame(width: cell, alignment: .leading)
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(background)
        let size = CGSize(width: (cell + 10) * CGFloat(columns) + 14,
                          height: rows.map { row in (row.map { $0.1.size.height / scale }.max() ?? 0) + 24 }.reduce(0, +) + 24)
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height, alignment: .topLeading))
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage)
        let data = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try data.write(to: directory.appendingPathComponent("sheets/\(name).png"))
    }

    func testZContactSheets() throws {
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("sheets"), withIntermediateDirectories: true)
        for look in ["light", "dark", "accented"] {
            try sheet("widgets-small-\(look)", folder: "widgets", filters: ["small-", "-\(look).png"], columns: 4)
            try sheet("widgets-medium-\(look)", folder: "widgets", filters: ["medium-", "-\(look).png"], columns: 2)
            try sheet("widgets-large-\(look)", folder: "widgets", filters: ["large-", "-\(look).png"], columns: 3)
        }
        try sheet("widgets-xlarge-text", folder: "widgets-xlarge", columns: 4)
        try sheet("widgets-mac", folder: "widgets-mac", columns: 4)
        try sheet("widgets-lockscreen", folder: "widgets-lockscreen", columns: 3)
        try sheet("watch-42mm", folder: "watch", filters: ["42mm-", "-full"], columns: 3, background: .black)
        try sheet("watch-42mm-screens", folder: "watch", filters: ["42mm-home", "42mm-detail"], columns: 4, background: .black)
        try sheet("watch-46mm", folder: "watch", filters: ["46mm-"], columns: 4, background: .black)
        try sheet("complications", folder: "complications", columns: 4, scale: 4, background: .black)
    }
}
