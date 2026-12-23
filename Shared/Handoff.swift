import CryptoKit
import Foundation

/// A handoff waiting for the first numbers. It lapses, so an app that couldn't load any doesn't
/// jump to it once the connection is back.
struct PendingHandoff: Equatable {
    static let lifetime: TimeInterval = 30

    let target: HandoffTarget
    var received = Date()

    func isCurrent(at now: Date = Date()) -> Bool {
        abs(now.timeIntervalSince(received)) < Self.lifetime
    }
}

/// What Handoff passes between the iPhone and the Mac: the provider and the limit on
/// screen. The account is a digest, so no address or usage number leaves the app.
struct HandoffTarget: Hashable {
    /// Also listed under `NSUserActivityTypes` for both apps in project.yml.
    static let activityType = "com.sahil.meterkat.usage"

    /// Nil when the sender shows its Usage page with no provider picked out.
    var provider: String?
    var account: String?
    var windowID: String?

    init(providerKey: String? = nil, windowID: String? = nil) {
        guard let providerKey else { return }
        provider = Self.providerID(providerKey)
        account = Self.digest(providerKey)
        self.windowID = windowID
    }

    init?(_ activity: NSUserActivity) {
        guard activity.activityType == Self.activityType else { return nil }
        provider = activity.userInfo?["provider"] as? String
        account = activity.userInfo?["account"] as? String
        windowID = activity.userInfo?["window"] as? String
    }

    func fill(_ activity: NSUserActivity) {
        activity.title = "Usage"
        activity.isEligibleForHandoff = true
        activity.isEligibleForSearch = false
        activity.isEligibleForPublicIndexing = false
        activity.userInfo = userInfo
        activity.requiredUserInfoKeys = Set(userInfo.keys)
    }

    var userInfo: [String: String] {
        var info: [String: String] = [:]
        info["provider"] = provider
        info["account"] = account
        info["window"] = windowID
        return info
    }

    /// The same provider and limit among `providers`; nil when they aren't there. A side that
    /// doesn't know the account matches the only one of that provider.
    func match(in providers: [ProviderUsage]) -> (providerKey: String, windowID: String?)? {
        guard let provider else { return nil }
        let candidates = providers.filter { $0.id == provider }
        let unknown = "\(provider)|unknown"
        let only = candidates.count == 1 ? candidates.first : nil
        guard let found = candidates.first(where: { Self.digest($0.identityKey) == account })
            ?? only.flatMap({ $0.identityKey == unknown || account == Self.digest(unknown) ? $0 : nil })
        else { return nil }
        return (found.identityKey, found.windows.contains { $0.id == windowID } ? windowID : nil)
    }

    private static func providerID(_ key: String) -> String {
        String(key.prefix { $0 != "|" })
    }

    private static func digest(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}
