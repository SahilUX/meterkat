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

/// What to do with a pairing that names no saved client: the setup guide's, from typed fields or a
/// link that carries a token. A redeemed one-time code doesn't come here: `redeemPairing` has already
/// matched it, and its pairing is always saved.
enum PairingSave: Equatable {
    case add
    case update(UUID)
    /// The same computer by its id or token, but at none of its saved addresses: ask first.
    case confirm(UUID)
    /// A saved computer that has worked, and the new pairing for it doesn't connect.
    case keep(UUID)

    static func decide(_ config: CompanionConfig, fromLink: Bool, clients: [PairedClient], test: ConnectionTest) -> PairingSave {
        // Typed over a saved computer's own token: a new address for that computer. A link can carry
        // a token that is already saved, so there it proves nothing.
        func sharesToken(_ client: PairedClient) -> Bool {
            guard !fromLink, client.config.token == config.token else { return false }
            guard let saved = client.snapshot?.companionId, let found = test.companionID else { return true }
            return saved == found
        }
        guard let known = PairedClient.paired(in: clients, routes: config.routes, companionID: test.companionID)
                ?? clients.first(where: sharesToken) else { return .add }
        guard test.reached || known.snapshot == nil else { return .keep(known.id) }
        let addresses = Set(known.config.routes.map(\.baseURL))
        if addresses.isDisjoint(with: config.routes.map(\.baseURL)), !sharesToken(known) { return .confirm(known.id) }
        return .update(known.id)
    }

    /// Whether a pairing tested on a client's own page is saved. A one-time code is spent once it is
    /// redeemed, so its pairing is kept even when no address answers. Anything else can be tried
    /// again, and mustn't replace a pairing that works.
    static func isSaved(redeemed: Bool, test: ConnectionTest) -> Bool { redeemed || test.reached }
}
