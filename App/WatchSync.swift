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

    func publish(_ snapshot: UsageSnapshot?, isSample: Bool = false) {
        guard let data = encodedUsage(snapshot, isSample: isSample), WCSession.isSupported(),
              WCSession.default.activationState == .activated else { return }
        try? WCSession.default.updateApplicationContext(["usage": data])
    }

    /// Empties the watch: ending the demo must not leave its sample data there.
    func clear() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        try? WCSession.default.updateApplicationContext(["usage": Data()])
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
        publish(snapshot, isSample: isSample)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                 replyHandler: @escaping ([String: Any]) -> Void) {
        let (snapshot, isSample) = current
        guard message["requestUsage"] as? Bool == true,
              let data = encodedUsage(snapshot, isSample: isSample) else {
            replyHandler([:])
            return
        }
        replyHandler(["usage": data])
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    private func encodedUsage(_ snapshot: UsageSnapshot?, isSample: Bool) -> Data? {
        guard let snapshot else { return nil }
        return try? JSONEncoder().encode(WatchUsage(snapshot: snapshot, isSample: isSample))
    }
}
