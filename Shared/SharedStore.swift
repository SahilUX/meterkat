import Foundation

enum AppConstants {
    #if os(macOS)
    /// Team-prefixed: a Developer ID app can use it without a provisioning profile.
    static let appGroup = "627Y9R25T5.com.sahil.meterkat"
    static let appName = "Meterkat"
    #else
    static let appGroup = "group.com.sahil.meterkat"
    static let appName = "Meterkat"
    #endif
    static let backgroundRefreshID = "com.sahil.meterkat.refresh"
    static let urlScheme = "meterkat"
    static let defaultPort = 47300
}

/// Where the companion can be reached. The phone tries the local (LAN)
/// address first because it's fastest at home, then the remote one
/// (Tailscale or any other address reachable away from home).
struct CompanionConfig: Codable, Equatable {
    /// e.g. "http://192.168.1.20:47300"
    var localURL: String?
    /// e.g. "http://100.64.0.10:47300" or "http://my-mac.tailnet.ts.net:47300"
    var remoteURL: String?
    var token: String
    var pairingCode: String? = nil
    /// The companion machine's hostname from a pairing link, used to name a
    /// new client. Not saved, and not part of equality: it doesn't change
    /// where the companion is.
    var name: String? = nil

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.localURL == rhs.localURL && lhs.remoteURL == rhs.remoteURL && lhs.token == rhs.token && lhs.pairingCode == rhs.pairingCode
    }

    init(localURL: String?, remoteURL: String?, token: String, pairingCode: String? = nil) {
        self.localURL = Self.normalized(localURL)
        self.remoteURL = Self.normalized(remoteURL)
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        self.pairingCode = pairingCode
    }

    /// Parses a one-time `code=` pairing link, or an older `token=` link.
    /// The older single-address form `?url=<url>&token=<token>` is sorted
    /// into local or remote by looking at the host.
    init?(pairingURL: URL) {
        guard pairingURL.scheme == AppConstants.urlScheme,
              let items = URLComponents(url: pairingURL, resolvingAgainstBaseURL: false)?.queryItems,
              items.filter({ $0.name == "code" || $0.name == "token" }).count == 1,
              let credential = items.first(where: { $0.name == "code" || $0.name == "token" }),
              let credentialValue = credential.value, !credentialValue.isEmpty
        else { return nil }
        func value(_ name: String) -> String? { items.first(where: { $0.name == name })?.value }
        var local = value("local")
        var remote = value("remote")
        if let legacy = value("url") {
            if Self.isRemoteAddress(legacy) { remote = remote ?? legacy } else { local = local ?? legacy }
        }
        self.init(localURL: local, remoteURL: remote,
                  token: credential.name == "token" ? credentialValue : "",
                  pairingCode: credential.name == "code" ? credentialValue : nil)
        // "http://known-address@elsewhere" goes to elsewhere but reads like the known address.
        guard isComplete, !routes.contains(where: { $0.baseURL.contains("@") }) else { return nil }
        if let host = value("name")?.trimmingCharacters(in: .whitespacesAndNewlines), !host.isEmpty { name = host }
    }

    /// Accepts the pairing link as a string, e.g. from a QR code or the clipboard.
    init?(pairingString: String) {
        guard let url = URL(string: pairingString.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        self.init(pairingURL: url)
    }

    var routes: [CompanionRoute] {
        var result: [CompanionRoute] = []
        if let localURL { result.append(CompanionRoute(kind: .local, baseURL: localURL)) }
        if let remoteURL { result.append(CompanionRoute(kind: .remote, baseURL: remoteURL)) }
        return result
    }

    /// Every address in words, for a question about a link: a link can carry two, and either can be used.
    var addressList: String { Self.addressList(routes) }

    static func addressList(_ routes: [CompanionRoute]) -> String {
        routes.map(\.baseURL).joined(separator: " and ")
    }

    enum LinkMatch: Equatable { case saved, newAddress, otherMachine }

    /// Whether this link is for a machine already paired as `saved`. Any address that isn't saved needs a
    /// yes first: anyone can put a known address or name in a link next to their own address.
    func match(saved: CompanionConfig?, names: [String]) -> LinkMatch {
        let new = newRoutes(comparedTo: saved)
        if new.isEmpty { return .saved }
        let sameName = name.map { name in names.contains { $0.lowercased() == name.lowercased() } } ?? false
        return new.count < routes.count || sameName ? .newAddress : .otherMachine
    }

    func newRoutes(comparedTo saved: CompanionConfig?) -> [CompanionRoute] {
        let known = Set(saved?.routes.map(\.baseURL) ?? [])
        return routes.filter { !known.contains($0.baseURL) }
    }

    var isComplete: Bool { (!token.isEmpty || pairingCode != nil) && !routes.isEmpty }

    /// Adds a scheme and strips trailing slashes; empty input becomes nil. A public address without a
    /// port gets https, so a token doesn't cross the internet in the clear. With a port it is taken as
    /// the companion's own, which speaks plain HTTP.
    static func normalized(_ raw: String?) -> String? {
        guard var value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        if !value.contains("://") {
            let url = URL(string: "http://" + value)
            value = (url?.port == nil && isPublicHost(url?.host) ? "https://" : "http://") + value
        }
        while value.hasSuffix("/") { value.removeLast() }
        return value
    }

    /// False for a private, Tailscale or bare host, and for the domains home networks use.
    private static func isPublicHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")) else { return false }
        if host.contains(":") {
            // Loopback, unique local (Tailscale's too) and link-local; the rest is routed on the internet.
            return host != "::1" && !["fc", "fd", "fe8", "fe9", "fea", "feb"].contains(where: host.hasPrefix)
        }
        guard isRemoteAddress("http://" + host) else { return false }
        if [".ts.net", ".fritz.box", ".lan", ".home", ".internal", ".home.arpa", ".localdomain"].contains(where: host.hasSuffix) { return false }
        let octets = host.split(separator: ".").compactMap { Int($0) }
        return !(octets.count == 4 && octets[0] == 100 && (64...127).contains(octets[1]))
    }

    /// Tailscale (100.64.0.0/10, *.ts.net) and public hosts count as remote;
    /// private ranges, *.local and bare hostnames count as local.
    static func isRemoteAddress(_ raw: String) -> Bool {
        guard let host = URL(string: normalized(raw) ?? "")?.host?.lowercased() else { return false }
        if host.hasSuffix(".ts.net") { return true }
        if host.hasSuffix(".local") || !host.contains(".") { return false }
        let octets = host.split(separator: ".").compactMap { Int($0) }
        guard octets.count == 4 else { return true }
        switch (octets[0], octets[1]) {
        case (10, _), (192, 168), (127, _), (169, 254): return false
        case (172, 16...31): return false
        default: return true
        }
    }

    // Configs saved by 1.0 had a single `baseURL`.
    private enum CodingKeys: String, CodingKey { case localURL, remoteURL, token, baseURL }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let token = try c.decode(String.self, forKey: .token)
        var local = try c.decodeIfPresent(String.self, forKey: .localURL)
        var remote = try c.decodeIfPresent(String.self, forKey: .remoteURL)
        if local == nil, remote == nil, let legacy = try c.decodeIfPresent(String.self, forKey: .baseURL) {
            if Self.isRemoteAddress(legacy) { remote = legacy } else { local = legacy }
        }
        self.init(localURL: local, remoteURL: remote, token: token)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(localURL, forKey: .localURL)
        try c.encodeIfPresent(remoteURL, forKey: .remoteURL)
        try c.encode(token, forKey: .token)
    }
}

struct CompanionRoute: Codable, Equatable, Hashable {
    enum Kind: String, Codable {
        case local
        case remote

        var label: String { self == .local ? "Local network" : "Remote" }
        var systemImage: String { self == .local ? "wifi" : "globe" }
    }

    var kind: Kind
    var baseURL: String
}

/// One installation of the companion. The first saved client is the default.
struct PairedClient: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    var config: CompanionConfig
    var snapshot: UsageSnapshot?
    var history: UsageHistory?
    var lastRoute: CompanionRoute?
    /// This iPhone's owner device on the machine (iPhone app only). The owner token
    /// itself is in the Keychain, never here.
    var ownerDeviceID: String?
    /// The viewer device made for widgets and background refresh next to the owner one.
    var usageDeviceID: String?

    init(id: UUID = UUID(), name: String, config: CompanionConfig,
         snapshot: UsageSnapshot? = nil, history: UsageHistory? = nil,
         lastRoute: CompanionRoute? = nil, ownerDeviceID: String? = nil, usageDeviceID: String? = nil) {
        self.id = id
        self.name = name
        self.config = config
        self.snapshot = snapshot
        self.history = history
        self.lastRoute = lastRoute
        self.ownerDeviceID = ownerDeviceID
        self.usageDeviceID = usageDeviceID
    }

    /// The client a pairing link's companion is already saved as: an exact id match first, then
    /// `isSameCompanion`. `preferring` wins when a computer was saved twice.
    static func paired(in clients: [PairedClient], routes: [CompanionRoute], companionID: String?,
                       preferring preferred: UUID? = nil) -> PairedClient? {
        let ordered = clients.filter { $0.id == preferred } + clients.filter { $0.id != preferred }
        if let companionID, let exact = ordered.first(where: { $0.snapshot?.companionId == companionID }) { return exact }
        return ordered.first { $0.isSameCompanion(routes: routes, companionID: companionID) }
    }

    /// Whether this is the companion behind a pairing link. Its id decides when
    /// both are known. Otherwise they need a shared address, and a shared remote one if
    /// either has any: two networks can each have a computer at the same local address,
    /// and a wrong match would send one computer's token to the other.
    func isSameCompanion(routes: [CompanionRoute], companionID: String?) -> Bool {
        if let known = snapshot?.companionId, let companionID { return known == companionID }
        func overlap(_ a: [CompanionRoute], _ b: [CompanionRoute]) -> Bool {
            !Set(a.map(\.baseURL)).isDisjoint(with: b.map(\.baseURL))
        }
        guard overlap(config.routes, routes) else { return false }
        let before = config.routes.filter { $0.kind == .remote }, after = routes.filter { $0.kind == .remote }
        return (before.isEmpty && after.isEmpty) || overlap(before, after)
    }

    /// Whether `companionID` is known to be another computer's.
    func isOther(than companionID: String?) -> Bool {
        guard let known = snapshot?.companionId, let companionID else { return false }
        return known != companionID
    }

    /// Owner requests go to the client's addresses, so its owner token may stay only when a new
    /// pairing adds none. A matching companion id isn't enough: it's announced on the network, and
    /// another machine can claim it.
    func keepsOwnerAccess(movingTo routes: [CompanionRoute]) -> Bool {
        Set(routes).isSubset(of: config.routes)
    }

    /// Whether the owner token may stay when `new` replaces the saved pairing. Only the user, typing an
    /// address for the token already saved, can add one.
    func keepsOwnerAccess(replacedBy new: CompanionConfig, fromLink: Bool) -> Bool {
        (!fromLink && config.token == new.token) || keepsOwnerAccess(movingTo: new.routes)
    }

    /// The token to use with the addresses being saved. A link's addresses only ever get the link's own
    /// token: the saved one may be another machine's. A typed token replaces a saved one that was rejected.
    static func pairingToken(link: String?, saved: String?, typed: String) -> String {
        link ?? (typed.isEmpty ? saved ?? "" : typed)
    }

    /// How to remove a device a link left behind. Real ids are hex. Anything else came from a server
    /// that isn't a companion, and mustn't end up in a command.
    static func removalHint(deviceID: String) -> String {
        let isHex = !deviceID.isEmpty && deviceID.count <= 32 && deviceID.allSatisfy { "0123456789abcdef".contains($0) }
        return isHex ? "run `meterkat devices revoke \(deviceID)` on that machine"
            : "run `meterkat devices` on that machine and revoke the newest one"
    }

    /// The name used when a client is added without one.
    static let defaultName = "My computer"
    /// What builds up to 2.11 saved as the default name.
    private static let oldDefaultName = "Default companion"

    /// True for a name the app made up ("My computer", "Client 2"),
    /// which the companion's hostname may replace. A name the user typed is kept.
    static func isPlaceholderName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == Self.defaultName || trimmed == Self.oldDefaultName { return true }
        guard trimmed.hasPrefix("Client ") else { return false }
        let number = trimmed.dropFirst("Client ".count)
        return !number.isEmpty && number.allSatisfy(\.isNumber)
    }

    /// The name for a pairing: the one the user typed, else the link's.
    static func pairingName(typed: String, link: String?) -> String {
        isPlaceholderName(typed) ? link ?? typed : typed
    }

    /// Replaces a placeholder name with `host`, if there is one.
    mutating func adoptHostName(_ host: String?) {
        guard Self.isPlaceholderName(name),
              let host = host?.trimmingCharacters(in: .whitespacesAndNewlines), !host.isEmpty
        else { return }
        name = host
    }
}

/// Which account each label ("work", "default", or none) means, for accounts sent with an `accountIdentity`.
/// Widgets and settings keep an account by its name, so a name given once stays with its account: whatever
/// order the computers are in, whatever other computers call theirs, and after its computer is unpaired.
struct AccountNames: Codable, Equatable {
    struct Account: Codable, Equatable {
        var provider: String
        var identity: String
        /// What each computer that reported it last called it, lowercased.
        var labels: [UUID: String]
        /// Every name it has had, lowercased; "" for none. The first is part of its `identityKey`.
        var names: [String]
    }

    private(set) var accounts: [Account] = []

    private func index(_ provider: String, _ identity: String) -> Int? {
        accounts.firstIndex { $0.provider == provider && $0.identity == identity }
    }

    /// Sets `account`, `accountKey` and `accountNames` on every entry with an `accountIdentity`.
    mutating func name(_ reported: [(client: PairedClient, usages: [ProviderUsage])]) -> [[ProviderUsage]] {
        struct Present { var provider: String, identity: String, computer: String, labels: [(client: UUID, name: String)] }
        var present: [Present] = []
        for (client, usages) in reported {
            for usage in usages where usage.status != "not_signed_in" {
                let name = usage.account?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard let identity = usage.accountIdentity else { continue }
                if let index = present.firstIndex(where: { $0.provider == usage.id && $0.identity == identity }) {
                    present[index].labels.append((client.id, name))
                } else {
                    present.append(Present(provider: usage.id, identity: identity, computer: client.name, labels: [(client.id, name)]))
                }
            }
        }
        // The first account is "default" or, as the only one, nameless.
        func label(_ name: String) -> String { name.lowercased() == "default" ? "" : name.lowercased() }
        // A computer that now uses a label for another account had its key replaced: the name moves with it.
        accounts.removeAll { account in
            !present.contains { $0.provider == account.provider && $0.identity == account.identity }
                && present.contains { new in
                    new.provider == account.provider
                        && new.labels.contains { account.labels[$0.client] == label($0.name) }
                }
        }
        var shown: [String: String] = [:]
        for account in present {
            let index = self.index(account.provider, account.identity) ?? accounts.endIndex
            if index == accounts.endIndex {
                accounts.append(Account(provider: account.provider, identity: account.identity, labels: [:], names: []))
            }
            accounts[index].labels = Dictionary(account.labels.map { ($0.client, label($0.name)) }) { first, _ in first }
            func claim(_ name: String) -> Bool {
                let name = name.lowercased()
                if accounts[index].names.contains(name) { return true }
                if accounts.contains(where: { $0.provider == account.provider && $0.names.contains(name) }) { return false }
                accounts[index].names.append(name)
                return true
            }
            let given = account.labels.map(\.name).filter { !$0.isEmpty }
            let own = given.first { $0.lowercased() != "default" } ?? given.first ?? ""
            var name = own
            // Until a second account was added, this one had no name.
            if account.labels.contains(where: { label($0.name).isEmpty }) { _ = claim("") }
            if !claim(name) {
                let base = own.isEmpty ? account.computer : "\(own) (\(account.computer))"
                name = base
                var number = 2
                while !claim(name) {
                    name = "\(base) \(number)"
                    number += 1
                }
            }
            for label in account.labels { _ = claim(label.name) }
            shown["\(account.provider)|\(account.identity)"] = name
        }
        return reported.map { client, usages in
            usages.map { usage in
                // An older computer doesn't say which account its label means, so it isn't taken for another's.
                if usage.accountIdentity == nil, let name = usage.account?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
                   accounts.contains(where: { $0.provider == usage.id && $0.names.contains(name.lowercased()) && shown["\($0.provider)|\($0.identity)"] != nil }) {
                    var usage = usage
                    usage.reportedAccount = usage.account
                    usage.account = "\(name) (\(client.name))"
                    return usage
                }
                guard let identity = usage.accountIdentity, let name = shown["\(usage.id)|\(identity)"],
                      let index = self.index(usage.id, identity) else { return usage }
                var usage = usage
                usage.reportedAccount = usage.account
                usage.account = name.isEmpty ? nil : name
                usage.accountKey = accounts[index].names.first
                usage.accountNames = accounts[index].names
                return usage
            }
        }
    }
}

enum ClientMerge {
    static func refresh(_ clients: [PairedClient], timeout: TimeInterval = 12) async -> (clients: [PairedClient], errors: [UUID: String], didFetch: Bool) {
        var refreshed = clients
        var errors: [UUID: String] = [:]
        var didFetch = false
        await withTaskGroup(of: (UUID, Result<PairedClient, Error>).self) { group in
            for client in clients {
                group.addTask {
                    do { return (client.id, .success(try await CompanionClient.fetchClient(client, timeout: timeout))) }
                    catch { return (client.id, .failure(error)) }
                }
            }
            for await (id, result) in group {
                guard let index = refreshed.firstIndex(where: { $0.id == id }) else { continue }
                switch result {
                case .success(var client):
                    client.adoptHostName(client.snapshot?.host)
                    refreshed[index] = client
                    didFetch = true
                case .failure(let error): errors[id] = error.localizedDescription
                }
            }
        }
        return (refreshed, errors, didFetch)
    }

    /// `fetched` as it may be saved now. The app, its widgets and background refresh each fetch and
    /// save the same list, so since the request began (`requested`) another one may have saved newer
    /// usage (`saved`), and the user may have renamed a client or changed its owner access (`current`).
    static func reconciled(_ fetched: [PairedClient], requested: [PairedClient], current: [PairedClient],
                           saved: [PairedClient]) -> [PairedClient] {
        fetched.map { fetched in
            var client = fetched
            if let now = current.first(where: { $0.id == client.id }) {
                client.ownerDeviceID = now.ownerDeviceID
                client.usageDeviceID = now.usageDeviceID
                if now.name != requested.first(where: { $0.id == client.id })?.name { client.name = now.name }
            }
            let before = requested.first { $0.id == client.id }?.snapshot
            // Only what was saved since the request: a computer whose clock was ahead left a date that
            // would beat every later answer.
            if let other = saved.first(where: { $0.id == client.id }), other.config == client.config,
               let newer = other.snapshot, newer != before,
               client.snapshot == before || newer.generatedAt > client.snapshot?.generatedAt ?? .distantPast {
                client.snapshot = newer
                client.history = other.history
                client.lastRoute = other.lastRoute
            }
            return client
        }
    }

    /// Default client wins ties. An online result replaces a failed result
    /// for the same account; different known accounts remain separate.
    static func snapshot(_ clients: [PairedClient], unavailable: Set<UUID> = []) -> UsageSnapshot? {
        var names = AccountNames()
        return snapshot(clients, unavailable: unavailable, names: &names)
    }

    static func snapshot(_ clients: [PairedClient], unavailable: Set<UUID> = [], names: inout AccountNames) -> UsageSnapshot? {
        let snapshots = clients.compactMap(\.snapshot)
        guard !snapshots.isEmpty else { return nil }
        var providers: [ProviderUsage] = []
        var indexes: [String: Int] = [:]
        var costs: [String: APICost] = [:]
        var breakdowns: [String: UsageBreakdown] = [:]
        // A machine whose provider errored may not report the account. If
        // every other machine agrees on one account, it's the same login.
        var accounts: [String: [String: ProviderUsage]] = [:]
        let named = names.name(clients.map { ($0, $0.snapshot?.providers ?? []) })
        for usage in named.joined() {
            if let account = usage.account?.trimmingCharacters(in: .whitespacesAndNewlines), !account.isEmpty {
                accounts[usage.id, default: [:]][usage.identityKey] = usage
            }
        }
        for (client, reported) in zip(clients, named) {
            for var usage in reported {
                usage.sourceClientID = client.id
                usage.sourceClientName = client.name
                usage.sourceIsStale = unavailable.contains(client.id)
                if usage.accountIdentity == nil, usage.identityKey.hasSuffix("|unknown"), usage.status != "not_signed_in",
                   let known = accounts[usage.id], known.count == 1 {
                    let only = known.first?.value
                    // The history sent with this entry has its own name for the account: none.
                    usage.account = only?.accountIdentity == nil ? only?.account?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() : only?.account
                    usage.accountKey = only?.accountKey
                    usage.accountNames = only?.accountNames
                    usage.accountIsAssumed = true
                }
                let key = usage.identityKey
                if var cost = usage.apiCost {
                    cost.machines = 1
                    costs[key] = costs[key].map { $0.adding(cost) } ?? cost
                }
                // The split is account-wide, so any computer's will do; keep the newest.
                if let split = usage.breakdown, (split.asOf ?? .distantPast) > (breakdowns[key]?.asOf ?? .distantPast) {
                    breakdowns[key] = split
                }
                if let index = indexes[key] {
                    let current = providers[index]
                    let currentOnline = current.sourceClientID.map { !unavailable.contains($0) } ?? false
                    let currentScore = (current.isOK ? 4 : 0) + (current.stale == true ? 0 : 2) + (currentOnline ? 1 : 0)
                    let newScore = (usage.isOK ? 4 : 0) + (usage.stale == true ? 0 : 2) + (unavailable.contains(client.id) ? 0 : 1)
                    if newScore > currentScore { providers[index] = usage }
                } else {
                    indexes[key] = providers.count
                    providers.append(usage)
                }
            }
        }
        // A signed-in account makes a not-signed-in report from another
        // machine irrelevant for that provider.
        let signedIn = Set(providers.filter { $0.status != "not_signed_in" }.map(\.id))
        providers.removeAll { $0.status == "not_signed_in" && signedIn.contains($0.id) }
        for index in providers.indices {
            let key = providers[index].identityKey
            providers[index].apiCost = costs[key]
            providers[index].breakdown = breakdowns[key] ?? providers[index].breakdown
        }
        return UsageSnapshot(generatedAt: snapshots.map(\.generatedAt).max() ?? .now,
                             host: clients.first?.snapshot?.host,
                             companionVersion: clients.first?.snapshot?.companionVersion,
                             providers: providers)
    }

    static func history(_ clients: [PairedClient], snapshot: UsageSnapshot?) -> UsageHistory? {
        guard let snapshot else { return nil }
        var series: [UsageSeries] = []
        for provider in snapshot.providers {
            guard let client = clients.first(where: { $0.id == provider.sourceClientID }),
                  let history = client.history else { continue }
            for item in history.series(for: provider) {
                var chosen = item
                chosen.provider = provider.identityKey
                series.append(chosen)
            }
        }
        return UsageHistory(generatedAt: snapshot.generatedAt, series: series)
    }
}

/// Per-provider preferences. Decoding tolerates missing keys so fields can
/// be added without wiping saved settings.
struct ProviderSettings: Codable, Equatable {
    /// Off hides the provider everywhere (dashboard, widgets, alerts).
    var enabled = true
    var limitAlerts = true
    /// Alert once per window cycle when usage reaches this percent.
    var limitThreshold: Double = 80
    /// Window ids (`WindowSlot.windowID`) whose resets are announced.
    var resetAlertWindows: Set<String> = [WindowSlot.fiveHour.windowID]

    static let thresholdRange: ClosedRange<Double> = 50...100
    static let thresholdStep: Double = 5
    /// Only announce a reset if the window had at least this much usage.
    static let resetMinimumPercent: Double = 1

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ProviderSettings()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? defaults.enabled
        limitAlerts = try c.decodeIfPresent(Bool.self, forKey: .limitAlerts) ?? defaults.limitAlerts
        limitThreshold = try c.decodeIfPresent(Double.self, forKey: .limitThreshold) ?? defaults.limitThreshold
        resetAlertWindows = try c.decodeIfPresent(Set<String>.self, forKey: .resetAlertWindows) ?? defaults.resetAlertWindows
    }

    func announcesReset(of windowID: String) -> Bool {
        resetAlertWindows.contains(windowID)
    }
}

enum UsageStyle: String, Codable, CaseIterable, Identifiable {
    /// Progress bar with a marker for how much of the window has elapsed.
    case bars
    /// Chart of usage so far against an even pace, with a projection.
    case graph

    var id: String { rawValue }
    var label: String { self == .bars ? "Bars" : "Graph" }
}

/// Whether bars and percentages show what's been used or what's left.
enum BarMode: String, Codable, CaseIterable, Identifiable {
    case used
    case remaining

    var id: String { rawValue }
    var label: String { self == .used ? "Used" : "Remaining" }

    /// "32% used" / "68% left".
    func percentText(used: Double) -> String {
        switch self {
        case .used: return "\(UsageFormat.percent(used)) used"
        case .remaining: return "\(UsageFormat.percent(max(100 - used, 0))) left"
        }
    }

    /// The number alone, for tight spaces: 32 or 68.
    /// Remaining never drops below 0, even when usage is over the limit.
    func value(used: Double) -> Double {
        self == .used ? used : max(100 - used, 0)
    }
}

/// How providers are ordered in Settings, on the Usage page and in widgets.
struct ProviderSort: Codable, Equatable {
    enum Key: String, Codable, CaseIterable, Identifiable {
        case manual, name, usageLeft, nextReset

        var id: String { rawValue }
        var label: String {
            switch self {
            case .manual: return "My order"
            case .name: return "Name"
            case .usageLeft: return "Usage left"
            case .nextReset: return "Next reset"
            }
        }
    }

    var key: Key = .manual
    var descending = false

    /// What each direction means for the key, ascending first.
    var directionLabels: (ascending: String, descending: String) {
        switch key {
        case .manual, .name: return ("A to Z", "Z to A")
        case .usageLeft: return ("Least left first", "Most left first")
        case .nextReset: return ("Soonest first", "Latest first")
        }
    }
}

/// What Settings holds for one account. Everything it doesn't say follows its provider.
struct AccountSettings: Codable, Equatable {
    /// Off hides the account from the app, widgets, watch and alerts.
    var shown = true
    /// Its own alerts; nil for the provider's.
    var alerts: ProviderSettings?

    init(shown: Bool = true, alerts: ProviderSettings? = nil) {
        self.shown = shown
        self.alerts = alerts
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shown = try c.decodeIfPresent(Bool.self, forKey: .shown) ?? true
        alerts = try c.decodeIfPresent(ProviderSettings.self, forKey: .alerts)
    }
}

struct UsageSettings: Codable, Equatable {
    var providers: [String: ProviderSettings] = [:]
    /// By `ProviderUsage.identityKey`, for the accounts that differ from their provider.
    var accounts: [String: AccountSettings] = [:]
    /// The `identityKey`s in the order the user dragged them to. Others follow in the computer's order.
    var accountOrder: [String] = []
    /// Always `.graph` since the 2026 redesign; kept so older builds can read it.
    var usageStyle: UsageStyle = .graph
    var barMode: BarMode = .used
    /// Provider ids in the order the user dragged them to. Ids left out follow in `ProviderID` order.
    var providerOrder: [String] = []
    var providerSort = ProviderSort()

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        providers = try c.decodeIfPresent([String: ProviderSettings].self, forKey: .providers) ?? [:]
        accounts = try c.decodeIfPresent([String: AccountSettings].self, forKey: .accounts) ?? [:]
        accountOrder = try c.decodeIfPresent([String].self, forKey: .accountOrder) ?? []
        usageStyle = try c.decodeIfPresent(UsageStyle.self, forKey: .usageStyle) ?? .graph
        barMode = try c.decodeIfPresent(BarMode.self, forKey: .barMode) ?? .used
        providerOrder = try c.decodeIfPresent([String].self, forKey: .providerOrder) ?? []
        // A sort added by a newer build falls back to the user's order.
        providerSort = (try? c.decodeIfPresent(ProviderSort.self, forKey: .providerSort)) ?? ProviderSort()
    }

    subscript(provider: ProviderID) -> ProviderSettings {
        get { providers[provider.rawValue] ?? ProviderSettings() }
        set { providers[provider.rawValue] = newValue }
    }

    /// Unknown provider ids (from a newer companion) count as enabled.
    func isEnabled(_ providerID: String) -> Bool {
        providers[providerID]?.enabled ?? true
    }

    // MARK: Accounts

    /// Whether the account is shown, in a provider that is.
    func isShown(_ usage: ProviderUsage) -> Bool {
        accounts[usage.identityKey]?.shown ?? true
    }

    /// The alerts of an account: its own, else its provider's.
    func alerts(for usage: ProviderUsage) -> ProviderSettings {
        accounts[usage.identityKey]?.alerts ?? providers[usage.id] ?? ProviderSettings()
    }

    func hasOwnAlerts(_ usage: ProviderUsage) -> Bool { accounts[usage.identityKey]?.alerts != nil }

    /// A provider's signed-in accounts in display order, hidden ones in their place.
    func accounts(of id: ProviderID, in snapshot: UsageSnapshot?) -> [ProviderUsage] {
        let all = (snapshot?.providers ?? []).filter { $0.id == id.rawValue && $0.status != "not_signed_in" }
        return all.enumerated().sorted { lhs, rhs in
            let l = accountOrder.firstIndex(of: lhs.element.identityKey) ?? .max
            let r = accountOrder.firstIndex(of: rhs.element.identityKey) ?? .max
            return l == r ? lhs.offset < rhs.offset : l < r
        }.map(\.element)
    }

    /// The snapshot as it is shown: without hidden accounts, each provider's in the order of Settings
    /// and named when there are several.
    func displayed(_ snapshot: UsageSnapshot) -> UsageSnapshot {
        var result = snapshot
        var seen = Set<String>()
        result.providers = snapshot.providers.flatMap { usage -> [ProviderUsage] in
            guard let id = usage.providerID else { return [usage] }
            guard seen.insert(usage.id).inserted else { return [] }
            let accounts = accounts(of: id, in: snapshot)
            guard accounts.count > 1 else { return accounts.isEmpty ? [usage] : accounts }
            let shown = accounts.filter(isShown)
            guard shown.count > 1 else { return shown }
            let peers = shown.map { AccountPeer(name: $0.account) }
            return shown.enumerated().map { index, usage in
                var usage = usage
                usage.accountPeers = peers
                usage.accountPosition = index
                return usage
            }
        }
        return result
    }

    /// The signed-in accounts `displayed` leaves out.
    func hiddenAccounts(in snapshot: UsageSnapshot) -> [ProviderUsage] {
        let shown = Set(displayed(snapshot).providers.map(\.identityKey))
        return snapshot.providers.filter { !shown.contains($0.identityKey) && $0.status != "not_signed_in" }
    }

    mutating func setShown(_ shown: Bool, _ usage: ProviderUsage) {
        accounts[usage.identityKey, default: AccountSettings()].shown = shown
        dropDefaults(usage)
    }

    mutating func setAlerts(_ alerts: ProviderSettings?, for usage: ProviderUsage) {
        accounts[usage.identityKey, default: AccountSettings()].alerts = alerts
        dropDefaults(usage)
    }

    private mutating func dropDefaults(_ usage: ProviderUsage) {
        if accounts[usage.identityKey] == AccountSettings() { accounts[usage.identityKey] = nil }
    }

    mutating func reorderAccounts(_ usages: [ProviderUsage]) {
        let keys = usages.map(\.identityKey)
        accountOrder = accountOrder.filter { !keys.contains($0) } + keys
    }

    var enabledProviders: [ProviderID] {
        ProviderID.allCases.filter { isEnabled($0.rawValue) }
    }

    /// Settings saved before a provider existed (OpenRouter, added in v4)
    /// have no entry for it, which would count as on. This turns such a
    /// provider on only if the companion reports usage for it, so an update
    /// doesn't add a "not signed in" provider everywhere. Nil when nothing
    /// changes, including before any provider setting was saved: onboarding
    /// presets those.
    func addingNewProviders(from snapshot: UsageSnapshot) -> UsageSettings? {
        guard !providers.isEmpty else { return nil }
        var settings = self
        for provider in ProviderID.allCases where providers[provider.rawValue] == nil {
            guard let usage = snapshot.provider(provider) else { continue }
            settings[provider].enabled = usage.isOK
        }
        return settings == self ? nil : settings
    }

    /// Whether the provider is in the Settings list. Without a saved choice, it is when the
    /// companion reports it, which is also when the Usage page shows it.
    func isAdded(_ provider: ProviderID, in snapshot: UsageSnapshot?) -> Bool {
        providers[provider.rawValue]?.enabled ?? (snapshot?.provider(provider) != nil)
    }

    /// The providers in the Settings list, in display order.
    func addedProviders(in snapshot: UsageSnapshot?, at date: Date = .now) -> [ProviderID] {
        ordered(ProviderID.allCases.filter { isAdded($0, in: snapshot) }, in: snapshot, at: date)
    }

    /// Adds a provider to the list or takes it out. Its alert choices are kept either way.
    mutating func setAdded(_ added: Bool, _ provider: ProviderID, in snapshot: UsageSnapshot?) {
        // Saves the choices the other providers only had by default, so the first change
        // doesn't leave them to `addingNewProviders`, which drops ones that aren't signed in.
        for other in ProviderID.allCases where providers[other.rawValue] == nil && snapshot?.provider(other) != nil {
            self[other].enabled = true
        }
        self[provider].enabled = added
        guard !providerOrder.isEmpty else { return }
        providerOrder.removeAll { $0 == provider.rawValue }
        if added { providerOrder.append(provider.rawValue) }
    }

    /// Saves the order the user dragged the list into.
    mutating func reorder(to providers: [ProviderID]) {
        providerOrder = providers.map(\.rawValue)
        providerSort = ProviderSort()
    }

    /// `ids` in display order. Providers without the sorted value come last in either direction.
    func ordered(_ ids: [ProviderID], in snapshot: UsageSnapshot?, at date: Date = .now) -> [ProviderID] {
        let known = ProviderID.allCases
        let mine = ids.sorted { lhs, rhs in
            let l = providerOrder.firstIndex(of: lhs.rawValue) ?? .max, r = providerOrder.firstIndex(of: rhs.rawValue) ?? .max
            return l == r ? known.firstIndex(of: lhs)! < known.firstIndex(of: rhs)! : l < r
        }
        func windows(_ id: ProviderID) -> [UsageWindow] {
            (snapshot?.providers ?? []).filter { $0.id == id.rawValue }.flatMap(\.windows)
        }
        switch providerSort.key {
        case .manual:
            return mine
        case .name:
            let names = mine.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
            return providerSort.descending ? names.reversed() : names
        case .usageLeft:
            return sorted(mine) { windows($0).map { 100 - $0.effectivePercent(at: date) }.min() }
        case .nextReset:
            return sorted(mine) { windows($0).compactMap(\.resetsAt).filter { $0 > date }.min()?.timeIntervalSince(date) }
        }
    }

    private func sorted(_ ids: [ProviderID], by value: (ProviderID) -> Double?) -> [ProviderID] {
        let rows = ids.enumerated().map { (id: $0.element, offset: $0.offset, value: value($0.element)) }
        return rows.sorted { lhs, rhs in
            guard let l = lhs.value, let r = rhs.value else {
                return lhs.value == nil && rhs.value == nil ? lhs.offset < rhs.offset : lhs.value != nil
            }
            if l == r { return lhs.offset < rhs.offset }
            return providerSort.descending ? l > r : l < r
        }.map(\.id)
    }
}

/// Settings saved by 1.x, read once to seed `UsageSettings`.
private struct LegacyNotificationSettings: Decodable {
    var resetAlerts: Bool?
    var thresholdAlerts: Bool?
    var thresholds: [Double]?
}

/// App Group backed storage shared by the app and the widget extension.
enum SharedStore {
    private static let configKey = "companionConfig"
    private static let clientsKey = "pairedClients"
    private static let snapshotKey = "lastSnapshot"
    private static let accountNamesKey = "accountNames"
    private static let legacyNotificationSettingsKey = "notificationSettings"
    private static let usageSettingsKey = "usageSettings"
    private static let historyKey = "lastHistory"
    private static let firedThresholdsKey = "firedThresholds"
    private static let lastRouteKey = "lastRoute"
    private static let onboardingKey = "hasCompletedOnboarding"
    private static let demoKey = "demoModeEnabled"

    static var defaults: UserDefaults {
        UserDefaults(suiteName: AppConstants.appGroup) ?? .standard
    }

    static var config: CompanionConfig? {
        get { decode(CompanionConfig.self, key: configKey) }
        set { encode(newValue, key: configKey) }
    }

    static var clients: [PairedClient] {
        get {
            if let saved = decode([PairedClient].self, key: clientsKey) { return saved }
            guard let config else { return [] }
            let migrated = [PairedClient(name: lastSnapshot?.host ?? PairedClient.defaultName,
                                         config: config, snapshot: lastSnapshot,
                                         history: lastHistory, lastRoute: lastRoute)]
            encode(migrated, key: clientsKey)
            return migrated
        }
        set {
            encode(newValue, key: clientsKey)
            // Keep the original key for old app builds and onboarding.
            config = newValue.first?.config
        }
    }

    /// The clients' snapshots as one, with each account under the name it was given before.
    static func merge(_ clients: [PairedClient], unavailable: Set<UUID> = []) -> UsageSnapshot? {
        let saved = decode(AccountNames.self, key: accountNamesKey) ?? AccountNames()
        var names = saved
        let merged = ClientMerge.snapshot(clients, unavailable: unavailable, names: &names)
        if names != saved { encode(names, key: accountNamesKey) }
        return merged
    }

    /// `lastSnapshot` as Settings shows it.
    static var displayedSnapshot: UsageSnapshot? { lastSnapshot.map(usageSettings.displayed) }

    static var lastSnapshot: UsageSnapshot? {
        get { decode(UsageSnapshot.self, key: snapshotKey) }
        set { encode(newValue, key: snapshotKey) }
    }

    static var usageSettings: UsageSettings {
        get {
            if let settings = decode(UsageSettings.self, key: usageSettingsKey) { return settings }
            // Saved right away: the migration looks at the cached snapshot,
            // which the next fetch replaces.
            let settings = migratedSettings()
            encode(settings, key: usageSettingsKey)
            return settings
        }
        set { encode(newValue, key: usageSettingsKey) }
    }

    /// Carries over 1.x alert preferences. Providers an older companion never
    /// reported (OpenCode) start off, so upgrading doesn't add a "not signed
    /// in" provider everywhere; they can be turned on in Settings.
    private static func migratedSettings() -> UsageSettings {
        var settings = UsageSettings()
        let legacy = decode(LegacyNotificationSettings.self, key: legacyNotificationSettingsKey)
        let snapshot = lastSnapshot
        guard legacy != nil || snapshot != nil else { return settings }
        for provider in ProviderID.allCases {
            var p = ProviderSettings()
            if let legacy {
                p.limitAlerts = legacy.thresholdAlerts ?? p.limitAlerts
                p.limitThreshold = legacy.thresholds?.min() ?? p.limitThreshold
                p.resetAlertWindows = legacy.resetAlerts == false ? [] : [WindowSlot.fiveHour.windowID, WindowSlot.weekly.windowID]
            }
            if let snapshot {
                p.enabled = snapshot.provider(provider) != nil
            }
            settings[provider] = p
        }
        return settings
    }

    /// The route the last successful fetch used; tried first next time.
    static var lastRoute: CompanionRoute? {
        get { decode(CompanionRoute.self, key: lastRouteKey) }
        set { encode(newValue, key: lastRouteKey) }
    }

    static var hasCompletedOnboarding: Bool {
        get { defaults.bool(forKey: onboardingKey) }
        set { defaults.set(newValue, forKey: onboardingKey) }
    }

    /// The "Try with sample data" demo is on. Only this flag is saved: the sample
    /// data itself is rebuilt from `DemoData` each time and never written to the
    /// snapshot, history or client keys above, so widgets never see it. Read it
    /// through `DemoMode.isActive`, which ignores the flag next to a client that has answered.
    static var demoMode: Bool {
        get { defaults.bool(forKey: demoKey) }
        set { defaults.set(newValue, forKey: demoKey) }
    }

    static var lastHistory: UsageHistory? {
        get { decode(UsageHistory.self, key: historyKey) }
        set { encode(newValue, key: historyKey) }
    }

    /// Keys of limit alerts already delivered, as `FiredLimit.key`.
    static var firedThresholds: Set<String> {
        get { Set(defaults.stringArray(forKey: firedThresholdsKey) ?? []) }
        set { defaults.set(Array(newValue), forKey: firedThresholdsKey) }
    }

    private static func decode<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder.usage.decode(T.self, from: data)
    }

    private static func encode<T: Encodable>(_ value: T?, key: String) {
        guard let value, let data = try? JSONEncoder.usage.encode(value) else {
            defaults.removeObject(forKey: key)
            return
        }
        defaults.set(data, forKey: key)
    }
}
