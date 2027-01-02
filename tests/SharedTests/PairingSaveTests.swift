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
                        answers: [String: String?] = [:], editing: UUID? = nil) async -> PairingSave {
        PairingSave.decide(new, fromLink: fromLink, clients: clients, test: await test(new, answers: answers), editing: editing)
    }

    func testAnotherComputerIsAddedNextToTheSavedOne() async {
        let mac = saved(home)
        for fromLink in [true, false] {
            let elsewhere = await decide(config(moved, token: "new"), fromLink: fromLink, clients: [mac], answers: [moved: "bbb"])
            XCTAssertEqual(elsewhere, .add)
            let sameAddress = await decide(config(home, token: "new"), fromLink: fromLink, clients: [mac], answers: [home: "bbb"])
            XCTAssertEqual(sameAddress, .add, "Two networks can use the same local address")
            let first = await decide(config(home, token: "new"), fromLink: fromLink, clients: [], answers: [home: "aaa"])
            XCTAssertEqual(first, .add)
        }
    }

    func testNothingIsSavedUntilItConnects() async {
        for fromLink in [true, false] {
            let first = await decide(config(home, token: "typo"), fromLink: fromLink, clients: [])
            XCTAssertEqual(first, .keep(nil), "A dead first computer would stay ahead of the real one")
            let mac = saved(home)
            let working = await decide(config(home, token: "typo"), fromLink: fromLink, clients: [mac])
            XCTAssertEqual(working, .keep(mac.id))
        }
    }

    func testARedeemedPairingThatNeverAnsweredIsNotReplacedByATypo() async {
        let redeemed = saved(home, worked: false)
        let typo = await decide(config(home, token: "typo"), fromLink: false, clients: [redeemed])
        XCTAssertEqual(typo, .keep(redeemed.id), "Its one-time code is spent")
        let works = await decide(config(home, token: "new"), fromLink: false, clients: [redeemed], answers: [home: "aaa"])
        XCTAssertEqual(works, .update(redeemed.id))
        let elsewhere = await decide(config(moved, token: "new"), fromLink: false, clients: [redeemed], answers: [moved: "bbb"])
        XCTAssertEqual(elsewhere, .add)
    }

    func testAKnownComputerIsUpdatedNotSavedTwice() async {
        let other = saved(tail, id: "bbb"), mac = saved(home)
        for fromLink in [true, false] {
            let update = await decide(config(home, token: "new"), fromLink: fromLink, clients: [other, mac], answers: [home: "aaa"])
            XCTAssertEqual(update, .update(mac.id), "Not the default client")
        }
    }

    func testTypedDetailsAtNewAddresses() async {
        let mac = saved(home)
        let byID = await decide(config(moved, token: "new"), fromLink: false, clients: [mac], answers: [moved: "aaa"])
        XCTAssertEqual(byID, .confirm(mac.id), "Another machine can claim the id")
        let sameToken = await decide(config(moved, token: "saved"), fromLink: false, clients: [mac], answers: [moved: "aaa"])
        XCTAssertEqual(sameToken, .update(mac.id), "The user typed a new address for the saved token")
        let otherID = await decide(config(moved, token: "saved"), fromLink: false, clients: [mac], answers: [moved: "bbb"])
        XCTAssertEqual(otherID, .add)
        let edited = await decide(config(moved, token: "saved"), fromLink: false, clients: [mac], answers: [moved: "aaa"], editing: mac.id)
        XCTAssertEqual(edited, .update(mac.id))
    }

    func testALinkWithAnyNewAddressIsAQuestion() async {
        let mac = saved(home)
        func match(_ link: CompanionConfig, _ id: String?) -> PairingSave {
            PairingSave.match(link: link.routes, companionID: id, clients: [mac])
        }
        XCTAssertEqual(match(config(home, token: "new"), "aaa"), .update(mac.id))
        XCTAssertEqual(match(config(moved, token: "new"), "aaa"), .confirm(mac.id))
        XCTAssertEqual(match(config(home, tail, token: "new"), "aaa"), .confirm(mac.id),
                       "Anyone can put a known address in a link next to their own")
        let token = await decide(config(home, tail, token: "saved"), fromLink: true, clients: [mac], answers: [home: "aaa"])
        XCTAssertEqual(token, .confirm(mac.id), "A link can carry the saved token")
    }

    func testReplacingAClientsPairingWithAnotherComputersIsAQuestion() {
        let mac = saved(home), other = saved(tail, id: "bbb"), old = saved(home, id: nil)
        func match(_ local: String, _ id: String?, _ client: PairedClient) -> PairingSave {
            PairingSave.match(link: config(local, token: "new").routes, companionID: id, clients: [other, client], editing: client.id)
        }
        XCTAssertEqual(match(home, "aaa", mac), .update(mac.id))
        XCTAssertEqual(match(home, "ccc", mac), .confirm(mac.id), "The ids differ")
        XCTAssertEqual(match(moved, "ccc", mac), .confirm(mac.id))
        XCTAssertEqual(match(moved, nil, old), .confirm(old.id), "No address matches")
        XCTAssertEqual(match(home, nil, old), .update(old.id))
        XCTAssertEqual(match(moved, "bbb", mac), .taken(other.id))
        XCTAssertEqual(match(tail, nil, mac), .taken(other.id), "An older companion has no id, so its address decides")
    }

    func testAPairingIsNamedByTheUserOrItsOwnLink() {
        XCTAssertEqual(PairedClient.pairingName(typed: "Work Mac", link: "studio"), "Work Mac")
        XCTAssertEqual(PairedClient.pairingName(typed: "", link: "studio"), "studio")
        XCTAssertEqual(PairedClient.pairingName(typed: "Client 2", link: "studio"), "studio")
        XCTAssertEqual(PairedClient.pairingName(typed: "", link: nil), "")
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

    func testASavedAddressLeftOutIsNamed() {
        let both = config(home, tail, token: "saved")
        let localOnly = PairingSave.droppedNote(from: both, to: config(home, token: "new"))
        XCTAssertTrue(localOnly.contains("remote address: \(tail)"), localOnly)
        XCTAssertFalse(localOnly.contains(home), localOnly)
        XCTAssertTrue(PairingSave.droppedNote(from: both, to: config(nil, tail, token: "new")).contains("local address: \(home)"))
        XCTAssertEqual(PairingSave.droppedNote(from: both, to: config(moved, tail, token: "new")), "", "Moved, not left out")
        XCTAssertEqual(PairingSave.droppedNote(from: config(home, token: "saved"), to: both), "")
        XCTAssertEqual(PairingSave.droppedNote(from: both, to: both), "")
        XCTAssertTrue(PairingSave.droppedNote(from: both, to: config(tail, token: "new")).contains("local address: \(home)"), "typed in the other field")
    }

    func testAnOpenedLinkSaysWhetherTheComputerIsNew() {
        XCTAssertEqual(PairingSave.linkOutcome(change: nil, error: nil, isOwner: false), "Client added.")
        XCTAssertEqual(PairingSave.linkOutcome(change: nil, error: nil, isOwner: true), "Client added with owner access.")
        XCTAssertEqual(PairingSave.linkOutcome(change: "Mac was already paired.", error: nil, isOwner: false), "Mac was already paired.")
        XCTAssertTrue(PairingSave.linkOutcome(change: nil, error: "Timed out", isOwner: false).hasSuffix("couldn't be reached: Timed out"))
        let both = PairingSave.linkOutcome(change: "Its address was removed.", error: "Timed out", isOwner: false)
        XCTAssertTrue(both.contains("Timed out") && both.hasSuffix("Its address was removed."), both)
    }

    func testAFailedTestSaysWhatToCheck() async {
        let refused = await test(config(home, token: "typo"))
        XCTAssertTrue(refused.wasRejected)
        let silent = await ConnectionTest.run(config(home, token: "new"), probe: { _, _ in .failure(URLError(.timedOut)) },
                                              onResult: { _, _ in })
        XCTAssertFalse(silent.wasRejected)
        for editing in [true, false] {
            XCTAssertFalse(PairingSave.advice(rejected: false, editing: editing).contains("token"))
        }
        XCTAssertTrue(PairingSave.advice(rejected: true, editing: true).contains("Replace pairing"), "That page has no token field")
    }
}
