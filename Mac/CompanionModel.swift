import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins

// MARK: - Local companion install

/// Token and port from ~/.config/meterkat/config.json.
struct CompanionSettings {
    var token: String
    var port: Int
    /// Proves to the companion that a request comes from this Mac, also behind a reverse proxy.
    var localKey: String?

    static let localKeyHeader = "X-Meterkat-Local"
    static let path = NSHomeDirectory() + "/.config/meterkat/config.json"

    static func load() -> CompanionSettings? {
        guard let data = FileManager.default.contents(atPath: path),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let token = json["token"] as? String, !token.isEmpty else { return nil }
        return CompanionSettings(token: token, port: (json["port"] as? Int) ?? AppConstants.defaultPort,
                                 localKey: json["localKey"] as? String)
    }
}

enum Launchd {
    static let label = "com.sahil.meterkat.companion"
    static let plist = NSHomeDirectory() + "/Library/LaunchAgents/\(label).plist"
    static let log = NSHomeDirectory() + "/Library/Logs/meterkat.log"

    /// The service's LaunchAgent exists (`meterkat install` has run).
    static var isInstalled: Bool { FileManager.default.fileExists(atPath: plist) }

    /// Kickstarts the companion LaunchAgent, bootstrapping it first if it isn't loaded.
    static func start() -> Bool {
        let domain = "gui/\(getuid())"
        if run(["kickstart", "\(domain)/\(label)"]) { return true }
        guard FileManager.default.fileExists(atPath: plist) else { return false }
        _ = run(["bootstrap", domain, plist])
        return run(["kickstart", "\(domain)/\(label)"])
    }

    /// The LaunchAgent that opens this app at login. `meterkat install` writes the same one.
    enum LoginItem {
        static let label = "com.sahil.meterkat.menubar"
        static let plist = NSHomeDirectory() + "/Library/LaunchAgents/\(label).plist"

        static var isEnabled: Bool { FileManager.default.fileExists(atPath: plist) }

        static func migrateBundlePath() {
            guard let data = FileManager.default.contents(atPath: plist),
                  let agent = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let arguments = agent["ProgramArguments"] as? [String],
                  arguments.starts(with: ["/usr/bin/open", "-a"]) else { return }
            try? setEnabled(true)
        }

        /// Writes or removes the agent. launchd reads it at the next login.
        static func setEnabled(_ enabled: Bool) throws {
            if enabled {
                let agent: [String: Any] = [
                    "Label": label,
                    // --background: start in the menu bar and Dock without opening the window.
                    "ProgramArguments": ["/usr/bin/open", "-b", "com.sahil.meterkat.mac", "--args", "--background"],
                    "RunAtLoad": true,
                ]
                let data = try PropertyListSerialization.data(fromPropertyList: agent, format: .xml, options: 0)
                try FileManager.default.createDirectory(
                    atPath: (plist as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                try data.write(to: URL(fileURLWithPath: plist), options: .atomic)
            } else {
                _ = run(["bootout", "gui/\(getuid())/\(label)"])
                if isEnabled { try FileManager.default.removeItem(atPath: plist) }
            }
        }
    }

    fileprivate static func run(_ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}

enum QRCode {
    /// One pixel per module; scale it up with `.interpolation(.none)`.
    static func image(for text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: output.extent.size)
    }
}

// MARK: - Model

/// Polls the companion on this Mac over 127.0.0.1 with the token from its
/// config.json, so the Mac never needs pairing.
@MainActor
final class CompanionModel: ObservableObject {
    enum LinkState: Equatable {
        case connecting
        case online
        case offline
        case notInstalled
        case failed(String)
    }

    @Published private(set) var state: LinkState = .connecting
    @Published private(set) var snapshot: UsageSnapshot?
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var isRefreshing = false
    @Published private(set) var startMessage: String?
    /// Read for its provider order only. The rest of the Mac's settings are in `Prefs`.
    @Published private var arrangement = SharedStore.usageSettings
    var providerSort: ProviderSort { arrangement.providerSort }
    /// Samples per window, keyed by `historyKey`; empty when the companion
    /// doesn't record history.
    @Published private(set) var history: [String: [UsageSample]] = [:]
    /// The companion's own forecast per window, keyed by `historyKey`.
    @Published private(set) var predictions: [String: UsagePredictionData] = [:]
    private var historyFetchedAt: Date?
    private var isLoadingHistory = false

    private var poller: Task<Void, Never>?
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 35
        return URLSession(configuration: config)
    }()

    /// Off for the render previews, which shouldn't touch the widgets.
    private let publishesToWidgets: Bool

    /// `polling: false` fetches only on demand (used by `--render-icon`).
    init(polling: Bool = true) {
        publishesToWidgets = polling
        guard polling else { return }
        poller = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    var host: String? { snapshot?.host }

    /// Providers in the order chosen in Settings, then any this build doesn't know.
    var providers: [ProviderUsage] {
        ProviderUsage.sorted(snapshot.map(arrangement.displayed)?.providers ?? [], by: ordered(ProviderID.allCases).map(\.rawValue))
    }

    func ordered(_ ids: [ProviderID]) -> [ProviderID] { arrangement.ordered(ids, in: snapshot) }

    /// Changes the provider order here, in the menu bar and in the widgets.
    func arrange(_ change: (inout UsageSettings) -> Void) {
        var settings = SharedStore.usageSettings
        change(&settings)
        SharedStore.usageSettings = settings
        arrangement = settings
        WidgetBridge.reload()
    }

    /// Menu bar stacks for the providers that have limits to show and aren't hidden.
    func iconStacks(mode: BarMode, hidden: Set<String>, at date: Date = .now) -> [IconStack] {
        providers.compactMap { provider in
            let windows = provider.menuBarWindows
            guard !hidden.contains(provider.id), !windows.isEmpty else { return nil }
            let bars = windows.map { window in
                let values = window.barValues(mode: mode, at: date)
                return IconStack.Bar(fill: values.fill / 100, marker: values.marker)
            }
            return IconStack(providerID: provider.id, name: provider.numberedName, number: provider.accountNumber, bars: bars)
        }
    }

    /// `provider` is the entry's `identityKey`, so two accounts never share a series.
    static func historyKey(provider: String, window: String) -> String { "\(provider)/\(window)" }

    func samples(provider: String, window: String) -> [UsageSample] {
        history[Self.historyKey(provider: provider, window: window)] ?? []
    }

    func prediction(provider: String, window: String) -> UsagePredictionData? {
        predictions[Self.historyKey(provider: provider, window: window)]
    }

    /// The forecast the app shows for a window: the companion's, or one
    /// worked out from the recorded samples.
    func projection(provider: String, window: UsageWindow, now: Date) -> UsageProjection? {
        UsageProjection.resolve(window: window, samples: samples(provider: provider, window: window.id),
                                data: prediction(provider: provider, window: window.id), now: now)
    }

    /// Fetches history when a graph appears, unless the last fetch is recent.
    func loadHistoryIfStale() async {
        guard state == .online, let settings = CompanionSettings.load() else { return }
        if let fetched = historyFetchedAt, Date.now.timeIntervalSince(fetched) < 30 { return }
        await loadHistory(settings)
    }

    /// `force` asks the companion for a fresh snapshot (it allows one every
    /// 15 s), e.g. after a provider is turned on.
    func refresh(force: Bool = false) async {
        guard !isRefreshing else { return }
        guard let settings = CompanionSettings.load() else {
            state = .notInstalled
            snapshot = nil
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }
        await loadUsage(settings, force: force)
        if state == .online { await loadHistory(settings) }
    }

    func startCompanion() {
        startMessage = "Starting…"
        Task {
            let started = await Task.detached { Launchd.start() }.value
            guard started else {
                startMessage = "Couldn't start the service — run meterkat install"
                return
            }
            try? await Task.sleep(for: .seconds(2))
            await refresh()
            startMessage = state == .online ? nil : "Started, but not responding yet — check the log"
        }
    }

    private func loadUsage(_ settings: CompanionSettings, force: Bool = false) async {
        do {
            // A cold snapshot waits on the providers (keychain + HTTP), which can take ~25 s.
            let (data, code) = try await get(force ? "/v1/usage?refresh=1" : "/v1/usage", settings, timeout: 30)
            switch code {
            case 200:
                let decoded = try JSONDecoder.usage.decode(UsageSnapshot.self, from: data)
                snapshot = decoded
                lastUpdated = .now
                if publishesToWidgets { WidgetBridge.publish(decoded, settings: settings) }
                state = .online
                startMessage = nil
            case 401:
                state = .failed("Token rejected — check config.json")
            default:
                state = .failed("Meterkat returned HTTP \(code)")
            }
        } catch let error as URLError where error.code == .timedOut {
            // The service is up but still waiting on a provider — don't offer Start.
            state = .failed("Meterkat is slow to respond")
        } catch is URLError {
            state = .offline
        } catch {
            state = .failed("Unexpected response from Meterkat")
        }
    }

    /// Failures keep the last history; a companion without /v1/history (404)
    /// just means no history, and the graphs fall back to averages.
    private func loadHistory(_ settings: CompanionSettings) async {
        guard !isLoadingHistory else { return }
        isLoadingHistory = true
        defer { isLoadingHistory = false }
        do {
            let (data, code) = try await get("/v1/history", settings, timeout: 10)
            switch code {
            case 200:
                let decoded = try JSONDecoder.usage.decode(UsageHistory.self, from: data)
                apply(decoded)
                historyFetchedAt = .now
            case 404:
                history = [:]
                predictions = [:]
                historyFetchedAt = .now
            default:
                break
            }
        } catch {
            // Keep what we had; the next poll retries.
        }
    }

    /// The local companion names each series by provider id ("claude") and account.
    /// `DemoData` names them by `identityKey` ("claude|sample.user@…").
    private func apply(_ decoded: UsageHistory) {
        var byWindow: [String: [UsageSample]] = [:]
        var forecasts: [String: UsagePredictionData] = [:]
        for provider in snapshot?.providers ?? [] {
            let named = decoded.series.filter { $0.provider == provider.identityKey }
            for series in named + decoded.series(for: provider) {
                let key = Self.historyKey(provider: provider.identityKey, window: series.window)
                byWindow[key] = series.samples.sorted { $0.date < $1.date }
                if let prediction = series.prediction { forecasts[key] = prediction }
            }
        }
        history = byWindow
        predictions = forecasts
    }

    /// Fills the model with `DemoData`'s made-up snapshot and history, for
    /// the render previews (`--demo`). Never used by the running app.
    func loadSample(now: Date) {
        snapshot = DemoData.snapshot(now: now)
        apply(DemoData.history(now: now))
        lastUpdated = now
        state = .online
    }

    /// For the render previews: this many made-up ChatGPT accounts.
    func sampleAccounts(_ count: Int) {
        guard var sample = snapshot, let index = sample.providers.firstIndex(where: { $0.id == ProviderID.openai.rawValue }) else { return }
        let extra = (1..<max(count, 1)).map { offset in
            var account = sample.providers[index]
            account.account = offset == 1 ? "studio.team@example.com" : "account.\(offset + 1)@example.com"
            account.windows = account.windows.map { window in
                var window = window
                window.percent = min(window.percent + Double(offset) * 27, 100)
                return window
            }
            for (old, new) in zip(sample.providers[index].windows, account.windows) where old.percent > 0 {
                let scale = new.percent / old.percent
                history[Self.historyKey(provider: account.identityKey, window: new.id)] =
                    samples(provider: sample.providers[index].identityKey, window: old.id).map { point in
                        var point = point
                        point.percent *= scale
                        return point
                    }
            }
            return account
        }
        sample.providers.insert(contentsOf: extra, at: index + 1)
        snapshot = sample
    }

    /// For the render previews: hides a provider's nth account in this process only.
    func previewHiding(account number: Int, of provider: String) {
        guard let usage = providers.first(where: { $0.id == provider && $0.accountNumber == number }) else { return }
        arrangement.setShown(false, usage)
    }

    /// A section owns its pairing request so background refreshes cannot replace its code.
    func freshPairing() async -> Result<PairingInfo, PairingCodeFailure> {
        guard let settings = CompanionSettings.load() else { return .failure(.unavailable) }
        do {
            let (data, code) = try await get("/v1/pairing", settings, timeout: 4)
            guard code == 200 else { return .failure(code == 404 ? .updateRequired : .unavailable) }
            return .success(try JSONDecoder.usage.decode(PairingInfo.self, from: data))
        } catch {
            return .failure(.unavailable)
        }
    }

    private func get(_ path: String, _ settings: CompanionSettings, timeout: TimeInterval) async throws -> (Data, Int) {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(settings.port)\(path)")!, timeoutInterval: timeout)
        request.setValue("Bearer \(settings.token)", forHTTPHeaderField: "Authorization")
        request.setValue(settings.localKey, forHTTPHeaderField: CompanionSettings.localKeyHeader)
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}
