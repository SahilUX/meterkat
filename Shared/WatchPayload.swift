import Foundation

// What the iPhone sends the Watch over WatchConnectivity, and what the Watch
// hands its complications. Foundation only: the Watch app compiles this file
// without the rest of Shared. The wire format is additive, like `/v1/*`: new
// fields are optional, so an older iPhone or Watch build still decodes it.

struct WatchUsage: Codable, Equatable {
    var updatedAt: Date
    var providers: [WatchProvider]
    /// The iPhone is showing its "Try with sample data" demo, not a companion's usage.
    /// Absent in payloads from earlier builds.
    var isSample: Bool? = nil
    /// The accounts hidden in Settings, by name only, so a complication set to one can say so.
    var hidden: [WatchProvider]? = nil

    /// A row's account when it isn't the provider's only one, in at most `limit` characters.
    func shortAccount(of provider: WatchProvider, limit: Int) -> String? {
        guard provider.account != nil else { return nil }
        let accounts = providers.filter { $0.id == provider.id }
        guard accounts.count > 1, let index = accounts.firstIndex(where: { $0.key == provider.key }) else { return provider.account }
        return AccountName.short(accounts.map(\.account), at: index, limit: limit)
    }

    /// What to show at launch: the last application context, or the saved payload when a push brought
    /// newer numbers. Saved sample numbers never win, and an empty context clears.
    static func latest(context: WatchUsage?, saved: WatchUsage?) -> WatchUsage? {
        guard let context, let saved, saved.isSample != true, saved.updatedAt > context.updatedAt else { return context }
        return saved
    }
}

/// When the iPhone may push to the complications: watchOS allows a limited number of pushes a day.
enum ComplicationPush {
    static let interval: TimeInterval = 30 * 60

    /// `last` can be ahead of `now` once the clock has been set back.
    static func isDue(last: Date?, now: Date) -> Bool {
        guard let last else { return true }
        return now < last || now.timeIntervalSince(last) >= interval
    }
}

struct WatchProvider: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var status: String
    var windows: [WatchWindow]
    /// Sent when the provider has several accounts, which share `id`.
    var account: String? = nil
    /// Every name the account has had, lowercased, so a complication set to it finds it after a change.
    var accountNames: [String]? = nil

    /// Tells two accounts of one provider apart.
    var key: String { "\(id)|\(account ?? "")" }
}

struct WatchWindow: Codable, Equatable, Identifiable {
    var id: String
    var label: String
    /// Capped at 100: what Watch builds before 2.8 expect, and what gauges draw.
    var percent: Double
    var resetsAt: Date?
    /// The reading as reported, so over-limit usage shows as it is. Optional and
    /// additive: older Watch builds ignore it, and older payloads leave it nil.
    var reportedPercent: Double? = nil

    /// What text shows: the reported value when the iPhone sent one, held to
    /// 0...`maxShownPercent` (NaN reads as 0). The Watch screens and complications
    /// turn it into an `Int`, which traps on a non-finite or huge number.
    var shownPercent: Double {
        let value = reportedPercent ?? percent
        return value.isNaN ? 0 : min(max(value, 0), Self.maxShownPercent)
    }

    /// Far above any real over-limit reading, so only a bad one is cut off.
    static let maxShownPercent: Double = 9999
}

/// The last payload the Watch app received, kept in the App Group container so
/// the complications (a separate process) can read it. The Watch app writes it
/// and the widget extension reads it.
struct WatchUsageStore {
    /// The App Group the iPhone app and its widgets already use
    /// (`AppConstants.appGroup`; a test keeps the two equal).
    static let appGroup = "group.com.sahil.meterkat"
    private static let key = "watchUsage"
    static let providerIDsKey = "widgetProviderIDs"

    private let defaults: UserDefaults?

    init(suiteName: String = Self.appGroup) {
        defaults = UserDefaults(suiteName: suiteName)
    }

    var widgetProviderIDs: [String]? {
        get { defaults?.stringArray(forKey: Self.providerIDsKey) }
        nonmutating set { defaults?.set(newValue, forKey: Self.providerIDsKey) }
    }

    /// The saved payload, or nil when there is none, it can't be read, or the
    /// iPhone ended the sample data.
    func load() -> WatchUsage? {
        guard let data = defaults?.data(forKey: Self.key) else { return nil }
        return try? JSONDecoder().decode(WatchUsage.self, from: data)
    }

    /// Saves the payload; nil removes it, so nothing of the sample data stays behind.
    func save(_ usage: WatchUsage?) {
        guard let defaults else { return }
        if let usage, let data = try? JSONEncoder().encode(usage) {
            defaults.set(data, forKey: Self.key)
        } else {
            defaults.removeObject(forKey: Self.key)
        }
    }
}
