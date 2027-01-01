import Foundation
import WatchConnectivity

final class WatchSync: NSObject, WCSessionDelegate {
    static let shared = WatchSync()

    private override init() { super.init() }

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// `isNew` is false for saved numbers, which mustn't take the push that fresh ones need.
    func publish(_ snapshot: UsageSnapshot?, isSample: Bool = false, isNew: Bool = true) {
        guard let snapshot else { return clear() }
        guard let data = encodedUsage(snapshot, isSample: isSample), WCSession.isSupported(),
              WCSession.default.activationState == .activated else { return }
        try? WCSession.default.updateApplicationContext(context(usage: data, snapshot: snapshot))
        if isNew, !isSample { pushToComplications(data) }
    }

    /// For a background refresh, which can start the app before the session is ready.
    func publishWhenActive(_ snapshot: UsageSnapshot) async {
        guard WCSession.isSupported() else { return }
        for _ in 0..<15 where WCSession.default.activationState != .activated {
            guard (try? await Task.sleep(for: .milliseconds(200))) != nil else { return }
        }
        publish(snapshot)
    }

    /// Only at `ComplicationPush` intervals; the application context above brings every reading.
    private func pushToComplications(_ data: Data) {
        let session = WCSession.default
        let now = Date()
        guard session.isComplicationEnabled, session.remainingComplicationUserInfoTransfers > 0,
              ComplicationPush.isDue(last: lastPush, now: now) else { return }
        lastPush = now
        cancelPushes()
        session.transferCurrentComplicationUserInfo(["usage": data])
    }

    private func cancelPushes() {
        WCSession.default.outstandingUserInfoTransfers.filter(\.isCurrentComplicationInfo).forEach { $0.cancel() }
    }

    /// Stored, because the app is often started again for each background refresh.
    private var lastPush: Date? {
        get { UserDefaults.standard.object(forKey: "lastComplicationPush") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "lastComplicationPush") }
    }

    /// Empties the watch: ending the demo or removing the last client must not leave its numbers there.
    func clear() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        try? WCSession.default.updateApplicationContext(context(usage: Data(), snapshot: nil))
        cancelPushes()
    }

    func publishSettings() {
        let (snapshot, isSample) = current
        publish(snapshot, isSample: isSample, isNew: false)
    }

    private func context(usage: Data, snapshot: UsageSnapshot?) -> [String: Any] {
        let settings = SharedStore.usageSettings
        var payload: [String: Any] = ["usage": usage]
        if !settings.providers.isEmpty || snapshot != nil {
            payload[WatchUsageStore.providerIDsKey] = settings.addedProviders(in: snapshot).map(\.rawValue)
        }
        return payload
    }

    /// What the watch shows: the sample while the demo runs, otherwise the last real snapshot.
    private var current: (snapshot: UsageSnapshot?, isSample: Bool) {
        if DemoMode.isActive(flag: SharedStore.demoMode, clients: SharedStore.clients) {
            return (DemoData.snapshot(), true)
        }
        return (SharedStore.lastSnapshot, false)
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let (snapshot, isSample) = current
        publish(snapshot, isSample: isSample, isNew: false)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                 replyHandler: @escaping ([String: Any]) -> Void) {
        let (snapshot, isSample) = current
        guard message["requestUsage"] as? Bool == true else { return replyHandler([:]) }
        // Empty data tells the watch that there is nothing to show.
        guard snapshot != nil else { return replyHandler(["usage": Data()]) }
        replyHandler(encodedUsage(snapshot, isSample: isSample).map { ["usage": $0] } ?? [:])
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    private func encodedUsage(_ snapshot: UsageSnapshot?, isSample: Bool) -> Data? {
        guard let snapshot else { return nil }
        return try? JSONEncoder().encode(WatchUsage(snapshot: snapshot, settings: SharedStore.usageSettings, isSample: isSample))
    }
}
