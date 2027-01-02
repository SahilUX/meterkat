import Foundation
import SwiftUI
import WidgetKit

enum AppTab: Hashable {
    case dashboard
    case settings
}

@MainActor
final class UsageStore: ObservableObject {
    @Published var snapshot: UsageSnapshot? = SharedStore.lastSnapshot
    @Published var isLoading = false
    @Published var lastError: String?
    @Published var config: CompanionConfig? = SharedStore.config
    @Published private(set) var clients: [PairedClient] = SharedStore.clients
    @Published private(set) var clientErrors: [UUID: String] = [:]
    /// What each machine says about itself (GET /v1/me). Missing for companions before 2.5.0.
    @Published private(set) var machineInfo: [UUID: MachineMe] = [:]
    @Published var selectedTab: AppTab = .dashboard
    /// Bumped when the Settings tab is tapped while already selected; Settings pops to its home page.
    @Published private(set) var settingsHomeRequests = 0
    @Published var pairingMessage: String?
    /// A pairing that would replace a saved computer's, waiting for the user's answer.
    struct ReplacementQuestion: Identifiable, Equatable {
        let id = UUID()
        var name: String
        var addresses: String
    }
    @Published private(set) var replacementQuestion: ReplacementQuestion?
    private var replacementResponse: CheckedContinuation<Bool, Never>?

    /// Answers the question with this id. A late answer to an earlier question does nothing.
    func answerReplacement(_ id: UUID?, _ accepted: Bool) {
        guard let id, id == replacementQuestion?.id else { return }
        let response = replacementResponse
        replacementResponse = nil
        replacementQuestion = nil
        response?.resume(returning: accepted)
    }

    /// Asks before replacing `client`'s pairing. Always returns: iOS can drop an alert, so a newer
    /// question, or two minutes, counts as no.
    private func confirmReplacement(_ client: PairedClient, by routes: [CompanionRoute]) async -> Bool {
        await Self.closingScreenIsGone()
        answerReplacement(replacementQuestion?.id, false)
        let question = ReplacementQuestion(name: client.name, addresses: CompanionConfig.addressList(routes))
        let timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(120))
            guard !Task.isCancelled else { return }
            self?.answerReplacement(question.id, false)
        }
        defer { timeout.cancel() }
        let accepted = await withCheckedContinuation { response in
            replacementResponse = response
            replacementQuestion = question
        }
        return accepted && clients.contains { $0.id == client.id && $0.config == client.config }
    }

    /// An alert can't open over an alert or sheet that is still closing. Waits up to 3 seconds for it.
    private static func closingScreenIsGone() async {
        func isClosing() -> Bool {
            let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            return windows.contains { window in
                var top = window.rootViewController
                while let next = top?.presentedViewController {
                    if next.isBeingDismissed { return true }
                    top = next
                }
                return false
            }
        }
        for _ in 0..<30 where isClosing() { try? await Task.sleep(for: .milliseconds(100)) }
    }

    @Published var pendingPairing: CompanionConfig?
    /// What the Mac handed over, until the Usage page has opened it.
    @Published var handoff: PendingHandoff?
    /// Drives the onboarding full-screen cover. Settings can set it back to true.
    @Published var showOnboarding = !SharedStore.hasCompletedOnboarding
    /// The route (local or remote) the last successful fetch used.
    @Published var route: CompanionRoute? = SharedStore.lastRoute
    /// Per-provider preferences and display style. Change via `updateSettings`.
    @Published private(set) var settings: UsageSettings = SharedStore.usageSettings
    /// Recorded usage for each window's current cycle, for the graphs.
    @Published var history: UsageHistory? = SharedStore.lastHistory

    /// "Try with sample data" is on. The snapshot and history are then the fixed
    /// sample from `DemoData`, kept in memory only; nothing of it is saved, so a
    /// real pairing is never mixed with it and widgets never see it.
    @Published private(set) var isDemo = false

    private var autoRefreshTask: Task<Void, Never>?
    /// What came of owner access that couldn't be saved, for the message that ends the pairing.
    private var ownerSaveFailure: Task<String, Never>?
    /// The latest alert run; each run waits for the one before it.
    private var alertsTask: Task<Void, Never>?

    init() {
        guard SharedStore.demoMode else { return }
        if DemoMode.isActive(flag: true, clients: clients) {
            isDemo = true
            showOnboarding = false
            settings = UsageSettings()
            loadDemoData()
        } else {
            // A real pairing won while the app wasn't running.
            SharedStore.demoMode = false
        }
    }

    var isPaired: Bool { clients.contains { $0.config.isComplete } }

    /// There is something to show on the Usage tab: a real client or the sample.
    var showsUsage: Bool { isPaired || isDemo }

    /// "Try with sample data" may be offered: no client has ever answered and the demo isn't running.
    var canStartDemo: Bool { !isDemo && DemoMode.isAvailable(clients: clients) }

    /// Providers from the latest snapshot that are turned on, in the order chosen in Settings.
    var visibleProviders: [ProviderUsage] {
        guard let snapshot = snapshot.map(settings.displayed) else { return [] }
        let order = settings.ordered(ProviderID.allCases, in: snapshot).map(\.rawValue)
        return snapshot.providers.enumerated()
            .filter { settings.isEnabled($0.element.id) }
            .sorted { lhs, rhs in
                let lhsOrder = order.firstIndex(of: lhs.element.id) ?? .max
                let rhsOrder = order.firstIndex(of: rhs.element.id) ?? .max
                return lhsOrder == rhsOrder ? lhs.offset < rhs.offset : lhsOrder < rhsOrder
            }
            .map(\.element)
    }

    /// Saves settings, then re-evaluates alerts and widgets against them. In the
    /// demo they last only until it ends: nothing is saved and no alert fires.
    func updateSettings(_ newSettings: UsageSettings) {
        guard newSettings != settings else { return }
        settings = newSettings
        if isDemo { return }
        SharedStore.usageSettings = newSettings
        WatchSync.shared.publishSettings()
        WidgetCenter.shared.reloadAllTimelines()
        // A background refresh saves a newer snapshot than the one this screen still shows.
        if let latest = SharedStore.lastSnapshot ?? snapshot { processAlerts(latest) }
    }

    /// Fetches from the companion unless a fetch is already running.
    func refresh() async {
        if isDemo {
            let saved = SharedStore.clients
            if DemoMode.isAvailable(clients: saved) {
                // The sample is rebuilt so its reset times stay ahead of now.
                loadDemoData()
            } else {
                // A widget or background refresh reached a client while the app was suspended.
                clients = saved
                endDemo(returningToSetup: false)
                publishMerged()
            }
            // A saved client that never answered is still tried: its first real numbers end the demo.
        }
        guard isPaired, !isLoading else { return }
        _ = await fetchClients()
    }

    /// Saves a new client next to any others, without fetching from it.
    @discardableResult
    func addPairing(_ config: CompanionConfig, name: String = "", owner: OwnerGrant? = nil) -> UUID {
        endDemo(returningToSetup: false)
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = config.name ?? (clients.isEmpty ? PairedClient.defaultName : "Client \(clients.count + 1)")
        let added = PairedClient(name: trimmed.isEmpty ? fallback : trimmed, config: config)
        clients.append(added)
        if let owner { attachOrDiscard(owner, to: added.id) }
        persistClients()
        startLoop(refreshFirst: false)
        return added.id
    }

    /// Replaces a client's pairing, without fetching from it. False when the client is gone.
    private func updatePairing(_ id: UUID, name: String = "", config: CompanionConfig, owner: OwnerGrant? = nil, fromLink: Bool) -> Bool {
        guard let index = clients.firstIndex(where: { $0.id == id }) else { return false }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { clients[index].name = trimmed }
        if owner == nil, !clients[index].keepsOwnerAccess(replacedBy: config, fromLink: fromLink) { forgetOwnerAccess(id) }
        if clients[index].config != config {
            clients[index].snapshot = nil
            clients[index].history = nil
            clients[index].lastRoute = nil
        }
        clients[index].config = config
        if let owner { attachOrDiscard(owner, to: id) }
        persistClients()
        return true
    }

    func renameClient(_ id: UUID, to name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = clients.firstIndex(where: { $0.id == id }) else { return }
        clients[index].name = trimmed
        persistClients()
        await fetch(id)
    }

    /// Fetches from every client and returns this one's error message (nil on success).
    @discardableResult
    func fetch(_ id: UUID) async -> String? {
        _ = await fetchClients()
        return clientErrors[id]
    }

    enum TestedPairing {
        /// The client, and what changed if it was saved before.
        case saved(UUID, String?)
        case notSaved(String)
    }

    /// Saves tested typed fields, or a tested link that carries a token, as `PairingSave.decide` says.
    func saveTested(_ config: CompanionConfig, name: String = "", fromLink: Bool, test: ConnectionTest,
                    editing: UUID? = nil) async -> TestedPairing {
        let id: UUID
        switch PairingSave.decide(config, fromLink: fromLink, clients: clients, test: test, editing: editing) {
        case .add:
            guard editing == nil else { return .notSaved("That client was removed.") }
            return .saved(addPairing(config, name: name), nil)
        case .keep(let known):
            let outcome = known.map { "\(self.name(of: $0)) keeps its saved pairing" } ?? "nothing was saved"
            return .notSaved("Couldn't connect, so \(outcome). "
                + PairingSave.advice(rejected: test.wasRejected, editing: editing != nil))
        case .taken(let known):
            return .notSaved("This machine is already paired, as \(self.name(of: known)).")
        case .confirm(let known):
            guard let client = clients.first(where: { $0.id == known }), await confirmReplacement(client, by: config.routes) else {
                return .notSaved("Kept \(self.name(of: known)).")
            }
            id = known
        case .update(let known):
            id = known
        }
        guard let client = clients.first(where: { $0.id == id }) else { return .notSaved("That client was removed.") }
        let isOther = client.isOther(than: test.companionID)
        let losesOwner = client.ownerDeviceID != nil
            && (isOther || !client.keepsOwnerAccess(replacedBy: config, fromLink: fromLink))
        // Typed on the client's own page, a cleared address was the user's choice.
        let dropped = editing == nil || fromLink ? PairingSave.droppedNote(from: client.config, to: config) : ""
        if isOther { forgetOwnerAccess(id) }
        guard updatePairing(id, name: editing == nil ? "" : name, config: config, fromLink: fromLink) else {
            return .notSaved("That client was removed.")
        }
        let changes = dropped + Self.ownerNote(losesOwner)
        if editing != nil { return .saved(id, changes.isEmpty ? nil : "\(client.name) has a new pairing.\(changes)") }
        return .saved(id, "\(client.name) was already paired. Its pairing is updated.\(changes)")
    }

    private func name(of id: UUID) -> String { clients.first { $0.id == id }?.name ?? "this machine" }

    func removeClient(_ id: UUID) {
        OwnerKeychain.delete(id)
        clients.removeAll { $0.id == id }
        clientErrors.removeValue(forKey: id)
        machineInfo.removeValue(forKey: id)
        // The demo keeps the loop: it rebuilds the sample.
        if clients.isEmpty, !isDemo { stopAutoRefresh() }
        persistClients()
        publishMerged()
        if clients.isEmpty {
            Task { await NotificationManager.clearAlerts() }
        } else if !isDemo {
            // The computers left may not have answered yet. The removed one's alerts still have to go.
            processAlerts(snapshot ?? UsageSnapshot(generatedAt: .now, host: nil, companionVersion: nil, providers: []))
        }
    }

    func makeDefault(_ id: UUID) {
        guard let index = clients.firstIndex(where: { $0.id == id }), index != 0 else { return }
        let chosen = clients.remove(at: index)
        clients.insert(chosen, at: 0)
        persistClients()
        publishMerged()
    }

    // MARK: Owner access

    enum RedeemedPairing {
        /// A new client, or the edited one with its new pairing.
        case saved(UUID)
        /// The link was for a machine that is already paired, and what changed there.
        case updated(UUID, String)
    }

    private enum PairingResult {
        /// A usage token to save: for the edited client or, with none, for a machine that isn't saved
        /// yet. With the device it belongs to, and any owner access that came with it.
        case ready(CompanionConfig, deviceID: String?, OwnerGrant?)
        case updated(UUID, String)
    }

    /// What this iPhone is called in a machine's device list.
    static var deviceName: String {
        let name = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "iPhone" : name
    }

    /// Redeems a link's one-time code and saves the pairing, whether or not the machine answers after
    /// that: the code can't be used again. `editing` is the client whose pairing the link replaces.
    func redeem(_ link: CompanionConfig, name: String = "", editing: UUID? = nil) async throws -> RedeemedPairing {
        switch try await redeemPairing(link, editing: editing) {
        case .updated(let id, let change):
            return .updated(id, change)
        case .ready(let paired, let deviceID, let owner):
            guard let editing else { return .saved(addPairing(paired, name: name, owner: owner)) }
            guard updatePairing(editing, name: name, config: paired, owner: owner, fromLink: true) else {
                throw await Self.abandon(deviceID, owner, routes: paired.routes, because: Self.removedMeanwhile)
            }
            return .saved(editing)
        }
    }

    private static let removedMeanwhile = "That client was removed, so its new pairing wasn't saved."

    /// Redeems the link's one-time code and names this iPhone, so the machine gives it a token of its
    /// own (companions before 2.5.0 answer with their shared token). An owner link
    /// (`meterkat pair --owner`) gives an owner device: its token goes in the Keychain. A machine that
    /// isn't paired yet also gets a viewer device for widgets and background refresh, which can't
    /// read the Keychain item.
    private func redeemPairing(_ link: CompanionConfig, editing: UUID?) async throws -> PairingResult {
        guard let code = link.pairingCode else { throw OwnerError.pairingFailed }
        let routes = link.routes
        let reply = try await OwnerAPI.pair(code: code, name: Self.deviceName, routes: routes)
        var paired = CompanionConfig(localURL: link.localURL, remoteURL: link.remoteURL, token: reply.token)
        paired.name = link.name
        let deviceID = reply.deviceId
        let grant = reply.role == "owner" ? deviceID.map { OwnerGrant(token: reply.token, deviceID: $0, usageDeviceID: nil) } : nil
        let companionID = await Self.companionID(routes: routes, token: reply.token)
        if let editing, !clients.contains(where: { $0.id == editing }) {
            throw await Self.abandon(deviceID, grant, routes: routes, because: Self.removedMeanwhile)
        }

        let target: PairedClient?
        switch PairingSave.match(link: routes, companionID: companionID, clients: clients, editing: editing) {
        case .add, .keep:
            target = nil
        case .update(let id):
            target = clients.first { $0.id == id }
        case .taken(let id):
            throw await Self.abandon(deviceID, grant, routes: routes, because: "This machine is already paired, as \(name(of: id)).")
        case .confirm(let id):
            guard let client = clients.first(where: { $0.id == id }), await confirmReplacement(client, by: routes) else {
                throw await Self.abandon(deviceID, grant, routes: routes, because: "Kept \(name(of: id)).")
            }
            target = client
        }
        // Nil when the user chose to replace the edited client with another machine.
        let known = target.flatMap { PairedClient.paired(in: [$0], routes: routes, companionID: companionID) }

        if let grant {
            return try await finishOwnerLink(link, token: reply.token, deviceID: grant.deviceID, known: known)
        }
        guard let known else {
            // Another machine mustn't get the old one's owner token.
            if let editing { forgetOwnerAccess(editing) }
            return .ready(paired, deviceID: deviceID, nil)
        }
        let losesOwner = known.ownerDeviceID != nil && (deviceID == nil || !known.keepsOwnerAccess(movingTo: routes))
        let changes = PairingSave.droppedNote(from: known.config, to: paired) + Self.ownerNote(losesOwner)
            + Self.earlierDevice(known.usageDeviceID, replacedBy: deviceID)
        if losesOwner { forgetOwnerAccess(known.id) }
        if editing != nil {
            if !changes.isEmpty { pairingMessage = "\(known.name) has a new pairing.\(changes)" }
            return .ready(paired, deviceID: deviceID, nil)
        }
        guard let index = clients.firstIndex(where: { $0.id == known.id }) else { return .ready(paired, deviceID: deviceID, nil) }
        replacePairing(at: index, with: paired, usageDeviceID: deviceID)
        persistClients()
        _ = await fetchClients()
        return .updated(known.id, "\(known.name) was already paired. Its pairing is updated.\(changes)")
    }

    /// A link's addresses and token replace the saved ones together. Keeping an old address would send
    /// it the new token, and keeping the old token would send it to a new address; either one may be
    /// another machine's, left by an earlier link.
    private func replacePairing(at index: Int, with paired: CompanionConfig, usageDeviceID: String?) {
        clients[index].config = CompanionConfig(localURL: paired.localURL, remoteURL: paired.remoteURL, token: paired.token)
        if let last = clients[index].lastRoute, !paired.routes.contains(last) { clients[index].lastRoute = nil }
        clients[index].usageDeviceID = usageDeviceID
    }

    private static func companionID(routes: [CompanionRoute], token: String) async -> String? {
        for route in routes {
            if case .success(let snapshot) = await CompanionClient.probe(route: route, token: token) { return snapshot.companionId }
        }
        return nil
    }

    private func finishOwnerLink(_ link: CompanionConfig, token: String, deviceID: String,
                                 known: PairedClient?) async throws -> PairingResult {
        let routes = link.routes
        var grant = OwnerGrant(token: token, deviceID: deviceID, usageDeviceID: nil)
        guard OwnerKeychain.isWritable() else {
            throw await Self.discard(grant, routes: routes, because: "Couldn't use the Keychain on this iPhone, so owner access can't be saved.")
        }
        let paired: CompanionConfig
        do {
            let usageCode = try await OwnerAPI.viewerPairingCode(routes: routes, ownerToken: token)
            let usage = try await OwnerAPI.pair(code: usageCode, name: "\(Self.deviceName) (usage)", routes: routes)
            grant.usageDeviceID = usage.deviceId
            var config = CompanionConfig(localURL: link.localURL, remoteURL: link.remoteURL, token: usage.token)
            config.name = link.name
            paired = config
        } catch {
            throw await Self.discard(grant, routes: routes, because: error.localizedDescription)
        }
        guard let known, let index = clients.firstIndex(where: { $0.id == known.id }) else {
            return .ready(paired, deviceID: grant.deviceID, grant)
        }
        guard attach(grant, to: known.id) else {
            throw await Self.abandon(deviceID, grant, routes: routes, because: "Couldn't save the owner token in the Keychain.")
        }
        replacePairing(at: index, with: paired, usageDeviceID: grant.usageDeviceID)
        persistClients()
        // This iPhone's earlier devices have no use any more. Ids saved under an address the link
        // doesn't have may be another machine's.
        if Set(known.config.routes).isSubset(of: routes) {
            let old = [known.ownerDeviceID, known.usageDeviceID].compactMap { $0 }.filter { $0 != deviceID && $0 != grant.usageDeviceID }
            Task { for id in old { try? await OwnerAPI.revoke(id, routes: routes, token: token) } }
        }
        _ = await fetchClients()
        return .updated(known.id, "Owner access added to \(known.name).\(PairingSave.droppedNote(from: known.config, to: paired))")
    }

    /// Gives up a redeemed pairing that isn't saved: revokes what an owner can, and says what the
    /// machine still lists. A viewer can't revoke itself.
    private static func abandon(_ deviceID: String?, _ grant: OwnerGrant?, routes: [CompanionRoute], because reason: String) async -> OwnerError {
        guard let grant else {
            return .http(0, deviceID.map { "\(reason) \(strayDevice($0, role: "a viewer"))" } ?? reason)
        }
        var reason = reason
        if let usage = grant.usageDeviceID {
            do { try await OwnerAPI.revoke(usage, routes: routes, token: grant.token) }
            catch { reason += " \(strayDevice(usage, role: "a viewer"))" }
        }
        return await discard(grant, routes: routes, because: reason)
    }

    /// Revokes an owner device this iPhone can't use, and says so when the machine still lists it.
    /// A machine refuses to revoke its last owner, for one.
    private static func discard(_ grant: OwnerGrant, routes: [CompanionRoute], because reason: String) async -> OwnerError {
        do {
            try await OwnerAPI.revoke(grant.deviceID, routes: routes, token: grant.token)
            return .http(0, reason)
        } catch {
            return .http(0, "\(reason) \(strayDevice(grant.deviceID, role: "an owner"))")
        }
    }

    private static func strayDevice(_ id: String, role: String) -> String {
        "The machine still lists \(deviceName) as \(role). To remove it, \(PairedClient.removalHint(deviceID: id))."
    }

    private static func ownerNote(_ lost: Bool) -> String {
        lost ? " Its address changed, so get owner access again to manage its devices." : ""
    }

    /// The device an earlier pairing left on the machine. Only an owner can revoke it there.
    private static func earlierDevice(_ id: String?, replacedBy new: String?) -> String {
        guard let id, id != new else { return "" }
        return " The machine may still list this iPhone's earlier pairing. To remove it, \(PairedClient.removalHint(deviceID: id))."
    }

    /// Saves the owner access that came with a pairing, or revokes it and says so.
    private func attachOrDiscard(_ grant: OwnerGrant, to id: UUID) {
        guard !attach(grant, to: id) else { return }
        let routes = clients.first { $0.id == id }?.config.routes ?? []
        forgetOwnerAccess(id)
        ownerSaveFailure = Task {
            let text = await Self.discard(grant, routes: routes, because: "Couldn't save the owner token in the Keychain, so owner access wasn't added.").localizedDescription
            pairingMessage = text
            return text
        }
    }

    private func attach(_ grant: OwnerGrant, to id: UUID) -> Bool {
        guard let index = clients.firstIndex(where: { $0.id == id }),
              OwnerKeychain.set(grant.token, for: id) else { return false }
        clients[index].ownerDeviceID = grant.deviceID
        clients[index].usageDeviceID = grant.usageDeviceID ?? clients[index].usageDeviceID
        return true
    }

    /// Adds owner access to a client that is already paired, from an owner link.
    /// Returns what else the link changed, if anything.
    func addOwnerAccess(to id: UUID, link: CompanionConfig) async throws -> String? {
        guard let code = link.pairingCode else { throw OwnerError.pairingFailed }
        let routes = link.routes
        guard OwnerKeychain.isWritable() else {
            throw OwnerError.http(0, "Couldn't use the Keychain on this iPhone, so owner access can't be saved. The link wasn't used.")
        }
        let reply = try await OwnerAPI.pair(code: code, name: Self.deviceName, routes: routes)
        guard let deviceID = reply.deviceId else { throw OwnerError.notOwnerLink }
        guard reply.role == "owner" else {
            // The code is used up, and a viewer can't revoke itself.
            throw OwnerError.http(0, "\(OwnerError.notOwnerLink.localizedDescription) \(Self.strayDevice(deviceID, role: "a viewer"))")
        }
        // Two machines can share a name, so the companion's id or an address has to match.
        let companionID = await Self.companionID(routes: routes, token: reply.token)
        guard let client = clients.first(where: { $0.id == id }),
              client.isSameCompanion(routes: routes, companionID: companionID) else {
            let grant = OwnerGrant(token: reply.token, deviceID: deviceID, usageDeviceID: nil)
            let name = clients.first { $0.id == id }?.name ?? "this machine"
            throw await Self.discard(grant, routes: routes, because: "Couldn't confirm that the link is for \(name).")
        }
        if case .ready(_, _, let grant) = try await finishOwnerLink(link, token: reply.token, deviceID: deviceID, known: client) {
            throw await Self.abandon(deviceID, grant, routes: routes, because: Self.removedMeanwhile)
        }
        let dropped = PairingSave.droppedNote(from: client.config, to: link)
        return dropped.isEmpty ? nil : "Owner access added to \(client.name).\(dropped)"
    }

    /// Drops this iPhone's owner token for a client; the usage token stays.
    func forgetOwnerAccess(_ id: UUID) {
        OwnerKeychain.delete(id)
        guard let index = clients.firstIndex(where: { $0.id == id }) else { return }
        clients[index].ownerDeviceID = nil
        clients[index].usageDeviceID = nil
        persistClients()
    }

    /// Asks each machine who it is (OS, version). Companions before 2.5.0 have no /v1/me.
    func refreshMachineInfo(missingOnly: Bool = false) async {
        let current = clients.filter { !missingOnly || machineInfo[$0.id] == nil }
        await withTaskGroup(of: (UUID, String, MachineMe?).self) { group in
            for client in current {
                group.addTask {
                    var routes = client.config.routes
                    if let last = client.lastRoute, let index = routes.firstIndex(of: last) {
                        routes.insert(routes.remove(at: index), at: 0)
                    }
                    return (client.id, client.config.token, try? await OwnerAPI.me(routes: routes, token: client.config.token))
                }
            }
            for await (id, token, me) in group {
                guard let me else { continue }
                machineInfo[id] = me
                // The device behind this client's usage token, marked as this iPhone's in the device list.
                if me.role == "viewer", let device = me.deviceId,
                   let index = clients.firstIndex(where: { $0.id == id }),
                   // The answer is about the token asked with, which a new pairing may have replaced.
                   clients[index].config.token == token, clients[index].usageDeviceID != device {
                    clients[index].usageDeviceID = device
                    persistClients()
                }
            }
        }
    }

    private func persistClients() {
        SharedStore.clients = clients
        config = clients.first?.config
        route = clients.first?.lastRoute
        SharedStore.lastRoute = route
    }

    private func publishMerged(isNew: Bool = false) {
        let merged = SharedStore.merge(clients, unavailable: Set(clientErrors.keys))
        let mergedHistory = ClientMerge.history(clients, snapshot: merged)
        SharedStore.lastSnapshot = merged
        SharedStore.lastHistory = mergedHistory
        // The sample stays on screen and on the watch until the demo ends.
        if !isDemo {
            snapshot = merged
            history = mergedHistory
            WatchSync.shared.publish(merged, isNew: isNew)
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: Demo mode

    /// Shows the sample data in place of a companion, for App Review and for trying the app
    /// before pairing or when the first pairing can't be reached. Does nothing once a client
    /// has answered.
    func startDemo() {
        guard canStartDemo else { return }
        SharedStore.demoMode = true
        isDemo = true
        // Alerts, provider switches and display choices made here end with the demo.
        settings = UsageSettings()
        lastError = nil
        selectedTab = .dashboard
        // Closes the setup guide without marking it done: leaving the demo puts it back.
        showOnboarding = false
        loadDemoData()
    }

    /// Back to the not-paired state, with none of the sample data left in the app, the
    /// saved settings, the widgets or the watch. A no-op outside the demo.
    /// `returningToSetup`: show the setup guide again if it was never finished, as
    /// before the demo. A real pairing replacing the demo passes false.
    func endDemo(returningToSetup: Bool = true) {
        guard isDemo else { return }
        SharedStore.demoMode = false
        isDemo = false
        snapshot = SharedStore.lastSnapshot
        history = SharedStore.lastHistory
        settings = SharedStore.usageSettings
        if returningToSetup, !SharedStore.hasCompletedOnboarding { showOnboarding = true }
        // A client that hadn't answered is tried again now, not on the next tick.
        if returningToSetup, isPaired { Task { await refresh() } }
        // The Usage tab remembers the page it was on; don't keep a sample provider's key.
        if let key = UserDefaults.standard.string(forKey: "dashboardProvider"), DemoData.isSampleProviderKey(key) {
            UserDefaults.standard.removeObject(forKey: "dashboardProvider")
        }
        WatchSync.shared.clear()
    }

    private func loadDemoData() {
        let now = Date.now
        let demo = DemoData.snapshot(now: now)
        snapshot = demo
        history = DemoData.history(now: now)
        WatchSync.shared.publish(demo, isSample: true)
    }

    func requestSettingsHome() {
        settingsHomeRequests += 1
    }

    func completeOnboarding() {
        SharedStore.hasCompletedOnboarding = true
        showOnboarding = false
    }

    func handleOpenURL(_ url: URL) {
        // Widgets and alerts open meterkat://open; only meterkat://pair links carry a pairing.
        guard url.host == "pair" else {
            if let key = ProviderUsage.identityKey(inAppURL: url) { UserDefaults.standard.set(key, forKey: "dashboardProvider") }
            selectedTab = .dashboard
            return
        }
        guard let newConfig = CompanionConfig(pairingURL: url) else {
            pairingMessage = "That link isn't a valid Meterkat pairing link."
            return
        }
        if clients.contains(where: { $0.config == newConfig }) { return acceptPairing(newConfig) }
        pendingPairing = newConfig
    }

    func continueHandoff(_ activity: NSUserActivity) {
        guard !showOnboarding, !isDemo, let target = HandoffTarget(activity) else { return }
        handoff = PendingHandoff(target: target)
        selectedTab = .dashboard
    }

    /// Connects to a config from a pairing link and reports the outcome in `pairingMessage`.
    func acceptPairing(_ newConfig: CompanionConfig) {
        pendingPairing = nil
        if clients.contains(where: { $0.config == newConfig }) {
            pairingMessage = "This client is already paired."
            return
        }
        selectedTab = .settings
        pairingMessage = nil
        ownerSaveFailure = nil
        Task {
            do {
                let id: UUID
                // Not `pairingMessage`: closing its alert during the fetch clears it.
                var change: String?
                if newConfig.pairingCode != nil {
                    switch try await redeem(newConfig) {
                    case .updated(_, let change):
                        pairingMessage = change
                        Haptics.play(.success)
                        return
                    case .saved(let added):
                        id = added
                    }
                } else {
                    let test = await ConnectionTest.run(newConfig) { _, _ in }
                    switch await saveTested(newConfig, fromLink: true, test: test) {
                    case .notSaved(let reason):
                        pairingMessage = reason
                        Haptics.play(.error)
                        return
                    case .saved(let saved, let note):
                        id = saved
                        change = note
                    }
                }
                let error = await fetch(id)
                Haptics.play(error == nil ? .success : .error)
                if let failure = await ownerSaveFailure?.value { change = [change ?? "Client added.", failure].joined(separator: " ") }
                let isOwner = clients.first { $0.id == id }?.ownerDeviceID != nil
                pairingMessage = PairingSave.linkOutcome(change: change, error: error, isOwner: isOwner)
            } catch {
                Haptics.play(.error)
                pairingMessage = error.localizedDescription
            }
        }
    }

    // MARK: Foreground auto-refresh

    /// Starts the 60s foreground loop (refreshes immediately). No-op if already running.
    func startAutoRefresh() {
        startLoop(refreshFirst: true)
    }

    func stopAutoRefresh() {
        autoRefreshTask?.cancel()
        autoRefreshTask = nil
    }

    // MARK: Private

    private func startLoop(refreshFirst: Bool) {
        guard autoRefreshTask == nil else { return }
        autoRefreshTask = Task { [weak self] in
            if !refreshFirst { try? await Task.sleep(for: .seconds(60)) }
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    /// Runs `NotificationManager.process` after any run still in flight, so a
    /// settings change during a fetch can't read the fired-alert history
    /// before the other run writes it and deliver the same alert twice.
    @discardableResult
    private func processAlerts(_ snapshot: UsageSnapshot) -> Task<Void, Never> {
        let previous = alertsTask
        let task = Task {
            await previous?.value
            await NotificationManager.process(snapshot)
        }
        alertsTask = task
        return task
    }

    private func fetchClients() async -> String? {
        isLoading = true
        defer { isLoading = false }
        let requested = clients
        let result = await ClientMerge.refresh(requested)
        // A pairing may have changed while requests were in flight.
        guard requested.map(\.id) == clients.map(\.id),
              zip(requested, clients).allSatisfy({ pair in pair.0.config == pair.1.config }) else { return nil }
        clients = ClientMerge.reconciled(result.clients, requested: requested, current: clients, saved: SharedStore.clients)
        clientErrors = result.errors
        // The demo began while this was in flight, and real numbers arrived: they win.
        if result.didFetch { endDemo(returningToSetup: false) }
        persistClients()
        publishMerged(isNew: result.didFetch)
        if !isDemo, let snapshot {
            if let adopted = settings.addingNewProviders(from: snapshot) { updateSettings(adopted) }
            // Not awaited: iOS may not answer before notifications are allowed, and pairing waits on this fetch.
            if result.didFetch { processAlerts(snapshot) }
        }
        lastError = result.didFetch ? nil : result.errors.values.first
        if result.didFetch { await refreshMachineInfo(missingOnly: true) }
        return lastError
    }
}
