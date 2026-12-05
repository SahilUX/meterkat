import SwiftUI
import WatchConnectivity
import WidgetKit

@main
struct MeterkatWatchApp: App {
    @StateObject private var store = WatchStore.shared

    init() {
        Brand.registerFonts()
        // The iPhone's payload can arrive while the app is in the background; the
        // session's delegate has to exist by then, not only once a view appears.
        _ = WatchStore.shared
    }

    var body: some Scene {
        WindowGroup { NavigationStack { WatchHomeView() }.environmentObject(store) }
            // Completes the system's background task for a payload delivered while the app wasn't open.
            .backgroundTask(.watchConnectivity) { }
    }
}

@MainActor
final class WatchStore: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = WatchStore()

    @Published var usage: WatchUsage?

    private let complicationStore = WatchUsageStore()

    private override init() {
        super.init()
        if let data = WCSession.default.receivedApplicationContext["usage"] as? Data {
            usage = try? JSONDecoder().decode(WatchUsage.self, from: data)
            shareWithComplications(usage)
        }
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        receiveUsage(from: applicationContext)
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        requestUsageIfReachable(session)
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        requestUsageIfReachable(session)
    }

    private nonisolated func requestUsageIfReachable(_ session: WCSession) {
        guard session.activationState == .activated, session.isReachable else { return }
        session.sendMessage(["requestUsage": true], replyHandler: { [weak self] reply in
            self?.receiveUsage(from: reply)
        }, errorHandler: { _ in })
    }

    private nonisolated func receiveUsage(from payload: [String: Any]) {
        guard let data = payload["usage"] as? Data else { return }
        // Empty data is the iPhone saying it has nothing to show (the sample data ended).
        let decoded = data.isEmpty ? nil : try? JSONDecoder().decode(WatchUsage.self, from: data)
        guard decoded != nil || data.isEmpty else { return }
        Task { @MainActor in
            usage = decoded
            shareWithComplications(decoded)
        }
    }

    /// Hands the payload to the complications through the App Group and redraws them. A nil
    /// payload (the iPhone ended its sample data) removes it, so the complications go back
    /// to asking for a sync instead of showing the demo.
    private func shareWithComplications(_ usage: WatchUsage?) {
        complicationStore.save(usage)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

private struct WatchHomeView: View {
    @EnvironmentObject private var store: WatchStore

    var body: some View {
        Group {
            if let usage = store.usage {
                List {
                    Section {
                        Text("AI usage")
                            .font(.headline)
                        if usage.isSample == true {
                            SampleDataLabel()
                        } else {
                            Text("Updated \(usage.updatedAt, style: .relative) ago")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    ForEach(usage.providers) { provider in
                        NavigationLink {
                            ProviderDetailView(provider: provider, isSample: usage.isSample == true)
                        } label: {
                            ProviderRow(provider: provider)
                        }
                    }
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "applewatch")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text("Open Meterkat on iPhone")
                        .font(.headline)
                        .multilineTextAlignment(.center)
                    Text("Usage appears after your iPhone syncs.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 8)
            }
        }
        .tint(.green)
    }
}

/// Marks the iPhone's demo data, so it is never mistaken for a real account.
private struct SampleDataLabel: View {
    var body: some View {
        Label("Sample data", systemImage: "testtube.2")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.orange)
    }
}

private struct ProviderRow: View {
    let provider: WatchProvider

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(provider.name).font(.headline)
                Spacer(minLength: 2)
                if let window = provider.windows.first {
                    Text("\(Int(window.percent.rounded()))%")
                        .font(.system(.caption, design: .rounded, weight: .bold))
                        .foregroundStyle(tint(window.percent))
                }
            }
            if let window = provider.windows.first {
                ProgressView(value: min(max(window.percent, 0), 100), total: 100)
                    .tint(tint(window.percent))
            } else {
                Text(provider.status == "ok" ? "No limit data" : provider.status.replacingOccurrences(of: "_", with: " "))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func tint(_ percent: Double) -> Color {
        percent >= 85 ? .red : percent >= 60 ? .orange : .green
    }
}

private struct ProviderDetailView: View {
    let provider: WatchProvider
    var isSample = false

    var body: some View {
        List {
            if isSample {
                SampleDataLabel()
            }
            Section(provider.name) {
                ForEach(provider.windows) { window in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(window.label)
                            Spacer()
                            Text("\(Int(window.percent.rounded()))%")
                                .fontWeight(.semibold)
                        }
                        ProgressView(value: min(max(window.percent, 0), 100), total: 100)
                            .tint(window.percent >= 85 ? .red : window.percent >= 60 ? .orange : .green)
                        if let reset = window.resetsAt {
                            Text(reset <= .now ? "Reset" : "Resets \(reset, style: .relative)")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle(provider.name)
    }
}
