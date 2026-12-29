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
        WindowGroup { NavigationStack { WatchHomeView() }.environmentObject(store).brandContext(.watch) }
            // Completes the system's background task for a payload delivered while the app wasn't open.
            .backgroundTask(.watchConnectivity) { await store.finishDelivery() }
    }
}

@MainActor
final class WatchStore: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = WatchStore()

    @Published var usage: WatchUsage?

    private let complicationStore = WatchUsageStore()

    private override init() {
        super.init()
        let context = WCSession.default.receivedApplicationContext
        saveWidgetProviders(from: context[WatchUsageStore.providerIDsKey] as? [String])
        if let data = context["usage"] as? Data {
            usage = WatchUsage.latest(context: try? JSONDecoder().decode(WatchUsage.self, from: data),
                                      saved: complicationStore.load())
            shareWithComplications(usage)
        }
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Holds the background task until the session has handed over everything it has: watchOS may
    /// suspend the app as soon as the task ends. Gives up after about ten seconds.
    func finishDelivery() async {
        let session = WCSession.default
        for _ in 0..<50 where session.activationState != .activated || session.hasContentPending {
            guard (try? await Task.sleep(for: .milliseconds(200))) != nil else { return }
        }
        // The delegate saves on the main actor, after the session has reported nothing pending.
        try? await Task.sleep(for: .milliseconds(200))
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let providerIDs = applicationContext[WatchUsageStore.providerIDsKey] as? [String]
        Task { @MainActor in
            if saveWidgetProviders(from: providerIDs) {
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
        receiveUsage(from: applicationContext)
    }

    /// A push for the complications. It can arrive after a newer application context.
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        // The iPhone has nothing to show any more: a push sent before that mustn't bring its numbers back.
        guard (session.receivedApplicationContext["usage"] as? Data)?.isEmpty != true else { return }
        receiveUsage(from: userInfo, onlyIfNewer: true)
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

    private nonisolated func receiveUsage(from payload: [String: Any], onlyIfNewer: Bool = false) {
        guard let data = payload["usage"] as? Data else { return }
        // Empty data is the iPhone saying it has nothing to show (the sample data ended).
        let decoded = data.isEmpty ? nil : try? JSONDecoder().decode(WatchUsage.self, from: data)
        guard decoded != nil || data.isEmpty else { return }
        Task { @MainActor in
            if onlyIfNewer, let decoded, let usage, decoded.updatedAt <= usage.updatedAt { return }
            usage = decoded
            shareWithComplications(decoded)
        }
    }

    @discardableResult
    private func saveWidgetProviders(from providerIDs: [String]?) -> Bool {
        guard let providerIDs, providerIDs != complicationStore.widgetProviderIDs else { return false }
        complicationStore.widgetProviderIDs = providerIDs
        return true
    }

    /// Hands the payload to the complications through the App Group and redraws them. A nil
    /// payload (the iPhone ended its sample data) removes it, so the complications go back
    /// to asking for a sync instead of showing the demo.
    private func shareWithComplications(_ usage: WatchUsage?) {
        complicationStore.save(usage)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

/// Draws the home screen with the latest payload, and ticks the "Synced 4 min ago" status.
private struct WatchHomeView: View {
    @EnvironmentObject private var store: WatchStore

    var body: some View {
        TimelineView(.everyMinute) { context in
            WatchHomeContent(usage: store.usage, now: context.date)
        }
    }
}
