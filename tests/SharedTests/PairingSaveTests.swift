import XCTest

@MainActor
final class PairingSaveTests: XCTestCase {
    private let home = "http://192.168.1.10:47300", moved = "http://192.168.1.66:47300", tail = "http://100.64.0.1:47300"

    private func snapshot(_ id: String?) -> UsageSnapshot {
        UsageSnapshot(generatedAt: referenceNow, host: "testbox", companionVersion: nil, providers: [], companionId: id)
    }

    private func config(_ local: String?, _ remote: String? = nil, token: String) -> CompanionConfig {
        CompanionConfig(localURL: local, remoteURL: remote, token: token)
    }

    /// A saved computer; `id` is what it answered with, and `worked` whether it ever answered.
    private func saved(_ local: String, id: String? = "aaa", worked: Bool = true) -> PairedClient {
        PairedClient(name: "Mac", config: config(local, token: "saved"), snapshot: worked ? snapshot(id) : nil)
    }

    private func test(_ config: CompanionConfig, answers: [String: String?] = [:]) async -> ConnectionTest {
        let found = answers.mapValues { snapshot($0) }
        return await ConnectionTest.run(config, probe: { route, _ in
            found[route.baseURL].map { .success($0) } ?? .failure(CompanionError.unauthorized)
        }, onResult: { _, _ in })
    }

    private func decide(_ new: CompanionConfig, fromLink: Bool, clients: [PairedClient],
                        answers: [String: String?] = [:]) async -> PairingSave {
        PairingSave.decide(new, fromLink: fromLink, clients: clients, test: await test(new, answers: answers))
    }

    func testAnotherComputerIsAddedNextToTheSavedOne() async {
        let mac = saved(home)
        for fromLink in [true, false] {
            let reached = await decide(config(moved, token: "new"), fromLink: fromLink, clients: [mac], answers: [moved: "bbb"])
            XCTAssertEqual(reached, .add)
            let unreached = await decide(config(moved, token: "new"), fromLink: fromLink, clients: [mac])
            XCTAssertEqual(unreached, .add)
            let sameAddress = await decide(config(home, token: "new"), fromLink: fromLink, clients: [mac], answers: [home: "bbb"])
            XCTAssertEqual(sameAddress, .add, "Two networks can use the same local address")
        }
        let first = await decide(config(home, token: "new"), fromLink: true, clients: [])
        XCTAssertEqual(first, .add)
    }

    func testAKnownComputerIsUpdatedOnlyWhenTheNewPairingConnects() async {
        let other = saved(tail, id: "bbb"), mac = saved(home)
        let works = await decide(config(home, token: "new"), fromLink: false, clients: [other, mac], answers: [home: "aaa"])
        XCTAssertEqual(works, .update(mac.id), "Not the default client")
        let rejected = await decide(config(home, token: "wrong"), fromLink: false, clients: [mac])
        XCTAssertEqual(rejected, .keep(mac.id))
        let neverWorked = saved(home, worked: false)
        let corrected = await decide(config(home, token: "new"), fromLink: false, clients: [neverWorked])
        XCTAssertEqual(corrected, .update(neverWorked.id))
    }

    func testAKnownComputerAtNewAddressesIsAQuestion() async {
        let mac = saved(home)
        let byID = await decide(config(moved, token: "new"), fromLink: true, clients: [mac], answers: [moved: "aaa"])
        XCTAssertEqual(byID, .confirm(mac.id), "Another machine can claim the id")
        let link = await decide(config(moved, token: "saved"), fromLink: true, clients: [mac], answers: [moved: "aaa"])
        XCTAssertEqual(link, .confirm(mac.id), "A link can carry the saved token")
        let typed = await decide(config(moved, token: "saved"), fromLink: false, clients: [mac], answers: [moved: "aaa"])
        XCTAssertEqual(typed, .update(mac.id), "The user typed a new address for the saved token")
        let otherID = await decide(config(moved, token: "saved"), fromLink: false, clients: [mac], answers: [moved: "bbb"])
        XCTAssertEqual(otherID, .add)
    }

    func testARedeemedPairingIsSavedEvenWhenNothingAnswers() async {
        let failed = await test(config(home, tail, token: "new"))
        let oneWorks = await test(config(home, tail, token: "new"), answers: [tail: "aaa"])
        XCTAssertTrue(PairingSave.isSaved(redeemed: true, test: failed))
        XCTAssertFalse(PairingSave.isSaved(redeemed: false, test: failed), "Typed fields mustn't replace a pairing that works")
        XCTAssertTrue(PairingSave.isSaved(redeemed: false, test: oneWorks))
    }

    func testTheResultDoesNotDependOnTheRowsOnScreen() async {
        let new = config(home, tail, token: "new")
        var rows = new.routes
        let snapshot = snapshot("aaa")
        let test = await ConnectionTest.run(new, probe: { _, token in
            token == "new" ? .success(snapshot) : .failure(CompanionError.unauthorized)
        }, onResult: { _, _ in rows = [] })
        XCTAssertTrue(rows.isEmpty)
        XCTAssertTrue(test.reached)
        XCTAssertEqual(test.results.count, 2)
    }

    func testTheFoundIDFollowsTheOrderOfTheAddresses() async {
        let both = await test(config(home, tail, token: "new"), answers: [home: "aaa", tail: "bbb"])
        XCTAssertEqual(both.companionID, "aaa")
        let old = await test(config(home, tail, token: "new"), answers: [home: String?.none, tail: "bbb"])
        XCTAssertEqual(old.companionID, "bbb")
    }
}
