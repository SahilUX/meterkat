import Foundation

/// What testing every address of a pairing found. Decisions use this copy, never the rows on
/// screen: a background refresh can change those while the test runs.
struct ConnectionTest {
    typealias Probe = @Sendable (CompanionRoute, String) async -> Result<UsageSnapshot, Error>

    /// In the order of the pairing's addresses, so `companionID` doesn't depend on which answers first.
    private var routes: [CompanionRoute]
    private(set) var results: [CompanionRoute: Result<UsageSnapshot, Error>] = [:]

    private var snapshots: [UsageSnapshot] { routes.compactMap { try? results[$0]?.get() } }
    var reached: Bool { !snapshots.isEmpty }
    var companionID: String? { snapshots.compactMap(\.companionId).first }
    /// A computer answered and refused the token.
    var wasRejected: Bool {
        results.values.contains { if case .failure(CompanionError.unauthorized) = $0 { return true } else { return false } }
    }

    /// Tests every address at once. `onResult` gets each answer as it arrives.
    @MainActor
    static func run(
        _ config: CompanionConfig,
        probe: @escaping Probe = { await CompanionClient.probe(route: $0, token: $1) },
        onResult: (CompanionRoute, Result<UsageSnapshot, Error>) -> Void
    ) async -> ConnectionTest {
        var test = ConnectionTest(routes: config.routes)
        await withTaskGroup(of: (CompanionRoute, Result<UsageSnapshot, Error>).self) { group in
            for route in config.routes {
                group.addTask { (route, await probe(route, config.token)) }
            }
            for await (route, result) in group {
                test.results[route] = result
                onResult(route, result)
            }
        }
        return test
    }
}

/// Where a new pairing is saved. A redeemed one-time code is spent, so its pairing is always saved
/// unless the user says no. Anything else can be tried again, so it is saved only once it connects.
enum PairingSave: Equatable {
    case add
    case update(UUID)
    /// It would replace this client with addresses, or a computer, that aren't saved for it: ask first.
    case confirm(UUID)
    /// Meant for one client, but another one already is this computer.
    case taken(UUID)
    /// It didn't connect. The client it is for, if there is one, stays as it is.
    case keep(UUID?)

    /// A link, whose computer answered with `companionID`. Anyone can put a known address or id in a
    /// link next to their own address, so an address that isn't saved always needs a yes. `editing` is
    /// the client whose pairing the user chose to replace.
    static func match(link routes: [CompanionRoute], companionID: String?, clients: [PairedClient],
                      editing: UUID? = nil) -> PairingSave {
        let known = PairedClient.paired(in: clients, routes: routes, companionID: companionID, preferring: editing)
        if let editing, let known, known.id != editing { return .taken(known.id) }
        guard let target = known ?? clients.first(where: { $0.id == editing }) else { return .add }
        let isSaved = Set(routes.map(\.baseURL)).isSubset(of: target.config.routes.map(\.baseURL))
        return isSaved && !target.isOther(than: companionID) ? .update(target.id) : .confirm(target.id)
    }

    /// Typed fields, or a link that carries a token.
    static func decide(_ config: CompanionConfig, fromLink: Bool, clients: [PairedClient], test: ConnectionTest,
                       editing: UUID? = nil) -> PairingSave {
        // Typed over a saved computer's own token: a new address for that computer. A link can carry
        // a token that is already saved, so there it proves nothing.
        func sharesToken(_ client: PairedClient) -> Bool {
            !fromLink && client.config.token == config.token && !client.isOther(than: test.companionID)
        }
        let known = PairedClient.paired(in: clients, routes: config.routes, companionID: test.companionID, preferring: editing)
            ?? clients.first(where: sharesToken)
        guard test.reached else { return .keep(editing ?? known?.id) }
        if fromLink { return match(link: config.routes, companionID: test.companionID, clients: clients, editing: editing) }
        if let editing { return .update(editing) }
        guard let known else { return .add }
        let addresses = Set(known.config.routes.map(\.baseURL))
        if addresses.isDisjoint(with: config.routes.map(\.baseURL)), !sharesToken(known) { return .confirm(known.id) }
        return .update(known.id)
    }

    // MARK: What the user is told

    /// What to do about a pairing that didn't connect. The page that edits a saved client has no token field.
    static func advice(rejected: Bool, editing: Bool) -> String {
        guard rejected else { return "Check the address and that the computer is on." }
        return editing ? "The computer refused the token. Use Replace pairing to scan a new code." : "The computer refused the token. Check it, or pair with a new code."
    }

    /// Names a saved address a new pairing leaves without a replacement, such as the remote one when
    /// only a local one was typed. Empty when there is none.
    static func droppedNote(from old: CompanionConfig, to new: CompanionConfig) -> String {
        let kinds = Set(new.routes.map(\.kind))
        let gone = old.newRoutes(comparedTo: new)
        var dropped = gone.filter { !kinds.contains($0.kind) }
        // The remote address typed into the local field takes the local one's place.
        if dropped.isEmpty, new.routes.count < old.routes.count { dropped = gone }
        guard let kind = dropped.first?.kind else { return "" }
        return " It no longer has a \(kind == .remote ? "remote" : "local") address: \(CompanionConfig.addressList(dropped)) was removed."
    }

    /// The message after an opened link was saved and its computer asked for usage. `change` is what
    /// the link changed on a computer saved before; nil for a new one.
    static func linkOutcome(change: String?, error: String?, isOwner: Bool) -> String {
        if let error {
            return "Pairing saved, but the client couldn't be reached: \(error)" + (change.map { "\n\n\($0)" } ?? "")
        }
        return change ?? (isOwner ? "Client added with owner access." : "Client added.")
    }
}
