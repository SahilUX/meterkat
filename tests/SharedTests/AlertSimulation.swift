import Foundation

/// Paired computers and the notifications their readings lead to, with the rules run in the order
/// `NotificationManager.process` runs them. Times are seconds after `referenceNow`.
/// Android's `AlertSimulation` does the same, so both platforms can run the same scenarios.
struct AlertSimulation {
    static let a = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
    static let b = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!
    static let c = UUID(uuidString: "00000000-0000-0000-0000-00000000000C")!
    static let weekEnd: Double = 3 * 86_400

    var clients: [PairedClient]
    var offline = Set<UUID>()
    var settings = UsageSettings()
    var screen: [LimitWarning] = []
    var fired = Set<String>()

    init(_ computers: UUID...) {
        clients = computers.map {
            PairedClient(id: $0, name: "Computer", config: CompanionConfig(localURL: "192.168.1.20:47300", remoteURL: nil, token: "fake-token"))
        }
    }

    /// `percent` nil leaves the window out. `fetched` is when the companion read it.
    mutating func report(_ computer: UUID, _ percent: Double?, account: String? = nil, id: String = "claude",
                         reset: Double? = weekEnd, fetched: Double, status: String = "ok", stale: Bool? = nil) {
        let windows = percent.map {
            [window(id: "weekly", kind: "weekly", label: "Weekly", percent: $0,
                    resetsAt: reset.map(referenceNow.addingTimeInterval), windowSeconds: 604_800)]
        } ?? []
        var usage = provider(id: id, account: account, status: status, windows: windows, stale: stale)
        usage.fetchedAt = referenceNow.addingTimeInterval(fetched)
        let index = clients.firstIndex { $0.id == computer }!
        clients[index].snapshot = UsageSnapshot(generatedAt: referenceNow, host: nil, companionVersion: nil, providers: [usage])
    }

    var merged: UsageSnapshot {
        ClientMerge.snapshot(clients, unavailable: offline)
            ?? UsageSnapshot(generatedAt: referenceNow, host: nil, companionVersion: nil, providers: [])
    }

    /// Returns the alerts that sound.
    @discardableResult
    mutating func refresh(at time: Double) -> [AlertRules.DueLimit] {
        let now = referenceNow.addingTimeInterval(time), snapshot = merged, settings = settings
        let limits = AlertRules.updated(AlertRules.live(fired, at: now), snapshot: snapshot, settings: settings,
                                        computers: Set(clients.map(\.id)), now: now)
        screen.removeAll { !AlertRules.keeps($0, live: limits, snapshot: snapshot, settings: settings, now: now) }
        let due = AlertRules.dueLimits(snapshot, settings: settings, live: limits, now: now)
        for alert in due {
            screen.removeAll { $0.identifier == alert.identifier || $0.isAbout(alert.fired) }
            screen.append(LimitWarning(identifier: alert.identifier, alertID: alert.fired.alertID, windowID: alert.fired.windowID,
                                       cycle: alert.window.resetsAt?.timeIntervalSince1970, computer: alert.fired.computer, date: now))
        }
        fired = Set(limits.map(\.key)).union(due.map(\.fired.key))
        return due
    }
}

/// SplitMix64, so a failing seed fails again.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
