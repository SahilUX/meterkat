import XCTest

final class ClientMergeTests: XCTestCase {
    private let config = CompanionConfig(localURL: "192.168.1.20:47300", remoteURL: nil, token: "fake-token")
    private let firstID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    private let secondID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

    private func client(_ id: UUID, _ name: String, generatedAt: Date = referenceNow, host: String? = nil,
                        providers: [ProviderUsage]?, history: UsageHistory? = nil) -> PairedClient {
        let snapshot = providers.map { UsageSnapshot(generatedAt: generatedAt, host: host, companionVersion: "2.5.0", providers: $0) }
        return PairedClient(id: id, name: name, config: config, snapshot: snapshot, history: history)
    }

    private func fiveHour(_ percent: Double) -> UsageWindow {
        window(percent: percent, resetsAt: referenceNow.addingTimeInterval(3_600))
    }

    func testNilWithoutAnySnapshot() {
        XCTAssertNil(ClientMerge.snapshot([]))
        XCTAssertNil(ClientMerge.snapshot([client(firstID, "Mac", providers: nil)]))
    }

    func testSingleClientIsTaggedWithItsSource() throws {
        let merged = try XCTUnwrap(ClientMerge.snapshot([client(firstID, "Mac", host: "mac", providers: [provider()])]))
        XCTAssertEqual(merged.host, "mac")
        XCTAssertEqual(merged.companionVersion, "2.5.0")
        XCTAssertEqual(merged.providers.count, 1)
        XCTAssertEqual(merged.providers[0].sourceClientID, firstID)
        XCTAssertEqual(merged.providers[0].sourceClientName, "Mac")
        XCTAssertEqual(merged.providers[0].sourceIsStale, false)
    }

    func testSameAccountOnTwoMachinesIsOneProvider() throws {
        let merged = try XCTUnwrap(ClientMerge.snapshot([
            client(firstID, "Mac", generatedAt: referenceNow, host: "mac", providers: [provider(account: "user@example.com", windows: [fiveHour(10)])]),
            client(secondID, "Linux", generatedAt: referenceNow.addingTimeInterval(30), host: "linux",
                   providers: [provider(account: "USER@example.com", windows: [fiveHour(20)])]),
        ]))
        XCTAssertEqual(merged.providers.count, 1)
        // Equal scores: the default (first) client wins.
        XCTAssertEqual(merged.providers[0].sourceClientID, firstID)
        XCTAssertEqual(merged.providers[0].windows.first?.percent, 10)
        XCTAssertEqual(merged.generatedAt, referenceNow.addingTimeInterval(30))
        XCTAssertEqual(merged.host, "mac")
    }

    func testDifferentAccountsStaySeparate() throws {
        let merged = try XCTUnwrap(ClientMerge.snapshot([
            client(firstID, "Mac", providers: [provider(account: "work@example.com")]),
            client(secondID, "Linux", providers: [provider(account: "home@example.com")]),
        ]))
        XCTAssertEqual(merged.providers.map(\.account), ["work@example.com", "home@example.com"])
    }

    func testOKResultBeatsAnError() throws {
        let merged = try XCTUnwrap(ClientMerge.snapshot([
            client(firstID, "Mac", providers: [provider(status: "error")]),
            client(secondID, "Linux", providers: [provider(status: "ok")]),
        ]))
        XCTAssertEqual(merged.providers.count, 1)
        XCTAssertEqual(merged.providers[0].sourceClientID, secondID)
        XCTAssertTrue(merged.providers[0].isOK)
    }

    func testFreshResultBeatsStaleOne() throws {
        let merged = try XCTUnwrap(ClientMerge.snapshot([
            client(firstID, "Mac", providers: [provider(stale: true)]),
            client(secondID, "Linux", providers: [provider(stale: false)]),
        ]))
        XCTAssertEqual(merged.providers[0].sourceClientID, secondID)
    }

    func testReachableClientBeatsUnreachableOne() throws {
        let merged = try XCTUnwrap(ClientMerge.snapshot([
            client(firstID, "Mac", providers: [provider()]),
            client(secondID, "Linux", providers: [provider()]),
        ], unavailable: [firstID]))
        XCTAssertEqual(merged.providers.count, 1)
        XCTAssertEqual(merged.providers[0].sourceClientID, secondID)
        XCTAssertEqual(merged.providers[0].sourceIsStale, false)

        let onlyOffline = try XCTUnwrap(ClientMerge.snapshot([client(firstID, "Mac", providers: [provider()])], unavailable: [firstID]))
        XCTAssertEqual(onlyOffline.providers[0].sourceIsStale, true)
        XCTAssertTrue(onlyOffline.providers[0].isStale)
    }

    func testErroredProviderWithoutAccountAdoptsTheOnlyKnownAccount() throws {
        let merged = try XCTUnwrap(ClientMerge.snapshot([
            client(firstID, "Mac", providers: [provider(account: nil, status: "error")]),
            client(secondID, "Linux", providers: [provider(account: "User@Example.com")]),
        ]))
        XCTAssertEqual(merged.providers.count, 1)
        XCTAssertEqual(merged.providers[0].sourceClientID, secondID)
    }

    func testUnknownAccountStaysSeparateWhenSeveralAreKnown() throws {
        let merged = try XCTUnwrap(ClientMerge.snapshot([
            client(firstID, "Mac", providers: [provider(account: nil, status: "error")]),
            client(secondID, "Linux", providers: [provider(account: "a@example.com"), provider(account: "b@example.com")]),
        ]))
        XCTAssertEqual(merged.providers.map(\.identityKey), ["claude|unknown", "claude|a@example.com", "claude|b@example.com"])
    }

    func testNotSignedInIsDroppedWhenAnotherMachineIsSignedIn() throws {
        let merged = try XCTUnwrap(ClientMerge.snapshot([
            client(firstID, "Mac", providers: [provider(account: nil, status: "not_signed_in"), provider(id: "openai", account: nil, status: "not_signed_in")]),
            client(secondID, "Linux", providers: [provider(account: "user@example.com")]),
        ]))
        XCTAssertEqual(merged.providers.map(\.identityKey), ["openai|unknown", "claude|user@example.com"])
    }

    func testAPICostIsSummedPerAccount() throws {
        let cost = APICost(weekUSD: 2, monthUSD: 5, priced: 1, unpriced: 0, machines: 7)
        let merged = try XCTUnwrap(ClientMerge.snapshot([
            client(firstID, "Mac", providers: [provider(apiCost: cost)]),
            client(secondID, "Linux", providers: [provider(apiCost: cost)]),
        ]))
        let total = try XCTUnwrap(merged.providers[0].apiCost)
        XCTAssertEqual(total.weekUSD, 4)
        XCTAssertEqual(total.monthUSD, 10)
        // Each snapshot counts as one machine, whatever it claimed.
        XCTAssertEqual(total.machines, 2)
    }

    func testNewestBreakdownWins() throws {
        func split(_ asOf: Date?, _ title: String) -> UsageBreakdown {
            UsageBreakdown(title: title, window: "weekly", asOf: asOf, rows: [])
        }
        let merged = try XCTUnwrap(ClientMerge.snapshot([
            client(firstID, "Mac", providers: [provider(breakdown: split(referenceNow, "old"))]),
            client(secondID, "Linux", providers: [provider(breakdown: split(referenceNow.addingTimeInterval(60), "new"))]),
        ]))
        XCTAssertEqual(merged.providers[0].sourceClientID, firstID)
        XCTAssertEqual(merged.providers[0].breakdown?.title, "new")
    }

    func testHistoryFollowsTheChosenSourceAndIsKeyedByIdentity() throws {
        func history(_ percent: Double) -> UsageHistory {
            UsageHistory(generatedAt: referenceNow, series: [
                UsageSeries(provider: "claude", window: "five_hour", resetsAt: nil, windowSeconds: nil,
                            points: [[referenceNow.timeIntervalSince1970, percent]], prediction: nil),
                UsageSeries(provider: "openai", window: "five_hour", resetsAt: nil, windowSeconds: nil,
                            points: [], prediction: nil),
            ])
        }
        let clients = [
            client(firstID, "Mac", providers: [provider(status: "error")], history: history(1)),
            client(secondID, "Linux", providers: [provider()], history: history(2)),
        ]
        let snapshot = try XCTUnwrap(ClientMerge.snapshot(clients))
        let merged = try XCTUnwrap(ClientMerge.history(clients, snapshot: snapshot))
        XCTAssertEqual(merged.series.count, 1)
        XCTAssertEqual(merged.series[0].provider, "claude|user@example.com")
        XCTAssertEqual(merged.series[0].samples.first?.percent, 2)
        XCTAssertEqual(merged.generatedAt, snapshot.generatedAt)

        XCTAssertNil(ClientMerge.history(clients, snapshot: nil))
    }

    /// Two accounts of one provider on one computer: each keeps its own series.
    private func labelled(_ name: String?, _ identity: String, _ percent: Double) -> ProviderUsage {
        var usage = provider(id: "zai", account: name, windows: [fiveHour(percent)])
        usage.accountIdentity = identity
        return usage
    }

    private func percents(_ clients: [PairedClient]) throws -> [String: Double] {
        let providers = try XCTUnwrap(ClientMerge.snapshot(clients)).providers
        return Dictionary(uniqueKeysWithValues: providers.map { ($0.account ?? "-", $0.windows[0].percent) })
    }

    func testTheSameLabelForTwoKeysStaysTwoAccounts() throws {
        let mac = client(UUID(), "Mac", providers: [labelled("default", "k1", 10), labelled("work", "k2", 20)])
        let mini = client(UUID(), "Mini", providers: [labelled("default", "k3", 30), labelled("Work", "k4", 40)])
        XCTAssertEqual(try percents([mac, mini]), ["default": 10, "work": 20, "default (Mini)": 30, "Work (Mini)": 40])
    }

    func testOneKeyOnTwoComputersIsOneAccountWhateverItsLabels() throws {
        let mac = client(UUID(), "Mac", providers: [labelled("default", "k1", 10), labelled("work", "k2", 20)])
        let mini = client(UUID(), "Mini", providers: [labelled(nil, "k2", 20)])
        XCTAssertEqual(try percents([mac, mini]), ["default": 10, "work": 20])
        XCTAssertEqual(try percents([client(UUID(), "A", providers: [labelled(nil, "k1", 5)]),
                                     client(UUID(), "B", providers: [labelled(nil, "k1", 5)])]), ["-": 5])
    }

    func testTwoComputersWithOneUnnamedKeyEachShowBoth() throws {
        XCTAssertEqual(try percents([client(UUID(), "Mac", providers: [labelled(nil, "k1", 1)]),
                                     client(UUID(), "Mini", providers: [labelled(nil, "k2", 2)])]), ["-": 1, "Mini": 2])
    }

    /// What a widget set to `account` shows after each step, with the names kept in between.
    private func widget(_ account: String, _ steps: [[PairedClient]]) throws -> [Double?] {
        var names = AccountNames()
        return try steps.map { clients in
            names = try JSONDecoder().decode(AccountNames.self, from: JSONEncoder().encode(names))
            let snapshot = try XCTUnwrap(ClientMerge.snapshot(clients, names: &names))
            return snapshot.choosing(account: account, of: .zai).provider(.zai)?.windows.first?.percent
        }
    }

    func testAChosenAccountStaysTheSameOne() throws {
        let macID = UUID(), miniID = UUID()
        let mac = client(macID, "Mac", providers: [labelled("default", "k1", 10), labelled("work", "k2", 20)])
        let mini = client(miniID, "Mini", providers: [labelled("default", "k3", 30), labelled("personal", "k1", 10)])
        // Paired, another default computer, unpaired and paired again.
        XCTAssertEqual(try widget("default", [[mac], [mac, mini], [mini, mac], [mini], [mini, mac]]), [10, 10, 10, 10, 10])
        let other = client(miniID, "Mini", providers: [labelled("default", "k3", 30)])
        XCTAssertEqual(try widget("default", [[mac], [other, mac], [other], [mac]]), [10, 10, nil, 10])
        // The other key was removed, so this one needs no name any more.
        XCTAssertEqual(try widget("default", [[mac], [client(macID, "Mac", providers: [labelled(nil, "k1", 11)])]]), [10, 11])
        // The key was replaced: the widget follows the name to the new one.
        XCTAssertEqual(try widget("work", [[mac], [client(macID, "Mac", providers: [labelled("default", "k1", 10), labelled("work", "k9", 90)])]]), [20, 90])
        let next = client(miniID, "Mini", providers: [labelled("default", "k8", 80)])
        XCTAssertEqual(try widget("default (Mini)", [[mac, other], [mac, next], [mac, client(miniID, "Mini", providers: [labelled("default", "k7", 70)])]]), [30, 80, 70])
        // A key both had is replaced on one of them.
        let shared = [client(macID, "Mac", providers: [labelled(nil, "k1", 1)]), client(miniID, "Mini", providers: [labelled(nil, "k1", 1)])]
        XCTAssertEqual(try widget("Mac", [shared, [client(macID, "Mac", providers: [labelled(nil, "k2", 2)]), shared[1]]]), [nil, 2])
    }

    func testAnAccountsKeyStaysWhenItsNameChanges() throws {
        var names = AccountNames()
        let id = UUID()
        let before = try XCTUnwrap(ClientMerge.snapshot([client(id, "Mac", providers: [labelled(nil, "k1", 1)])], names: &names))
        let after = try XCTUnwrap(ClientMerge.snapshot([client(id, "Mac", providers: [labelled("default", "k1", 1), labelled("work", "k2", 2)])], names: &names))
        XCTAssertEqual(before.providers.map(\.identityKey), ["zai|unknown"])
        XCTAssertEqual(after.providers.map(\.identityKey), ["zai|unknown", "zai|work"])
        XCTAssertEqual(after.providers.map(\.account), ["default", "work"])
    }

    func testAnOlderComputersLabelIsNotTakenForAnotherKey() throws {
        let old = client(UUID(), "Old", providers: [provider(id: "zai", account: "work", windows: [fiveHour(50)])])
        let new = client(UUID(), "New", providers: [labelled("work", "k2", 20)])
        XCTAssertEqual(try percents([old, new]), ["work (Old)": 50, "work": 20])
        XCTAssertEqual(try percents([new, old]), ["work (Old)": 50, "work": 20])
        // The usual order of updates: a widget on "work" stays with the computer that had it.
        let updated = client(old.id, "Old", providers: [labelled("work", "k5", 50)])
        XCTAssertEqual(try widget("work", [[new, old], [new, updated]]), [20, 20])
        // Without a name it is taken for the only account, as before.
        let unnamed = client(UUID(), "Old", providers: [provider(id: "zai", account: nil, windows: [fiveHour(20)])])
        XCTAssertEqual(try percents([new, unnamed]), ["work": 20])
    }

    func testARenamedAccountKeepsItsHistory() throws {
        var mini = client(UUID(), "Mini", providers: [labelled("work", "k4", 40)])
        mini.history = UsageHistory(generatedAt: referenceNow, series: [], accountSeries: [
            UsageSeries(provider: "zai", window: "five_hour", resetsAt: nil, windowSeconds: nil, points: [], account: "work")
        ])
        let clients = [client(UUID(), "Mac", providers: [labelled("work", "k2", 20)]), mini]
        let history = try XCTUnwrap(ClientMerge.history(clients, snapshot: ClientMerge.snapshot(clients)))
        XCTAssertEqual(history.series.map(\.provider), ["zai|work (mini)"])
    }

    func testEachAccountGetsItsOwnHistory() throws {
        let json = """
        {"generatedAt": "2026-10-25T00:00:00Z",
         "series": [{"provider": "claude", "account": "user@example.com", "window": "weekly", "points": [[1, 35]]}],
         "accountSeries": [{"provider": "claude", "account": "Two@example.com", "window": "weekly", "points": [[1, 47]]}]}
        """
        let history = try JSONDecoder.usage.decode(UsageHistory.self, from: Data(json.utf8))
        var second = provider()
        second.account = "two@example.com"
        var third = provider()
        third.account = "three@example.com"
        let clients = [client(firstID, "Mac", providers: [provider(), second, third], history: history)]
        let snapshot = try XCTUnwrap(ClientMerge.snapshot(clients))
        XCTAssertEqual(snapshot.providers.count, 3)
        let merged = try XCTUnwrap(ClientMerge.history(clients, snapshot: snapshot))
        XCTAssertEqual(merged.series(provider: "claude|user@example.com", window: "weekly")?.points, [[1, 35]])
        XCTAssertEqual(merged.series(provider: "claude|two@example.com", window: "weekly")?.points, [[1, 47]])
        XCTAssertNil(merged.series(provider: "claude|three@example.com", window: "weekly"))
    }

    func testALateFailedFetchKeepsWhatAWidgetSaved() {
        let before = client(firstID, "Mac", providers: [provider(windows: [fiveHour(10)])])
        let widget = client(firstID, "Mac", generatedAt: referenceNow.addingTimeInterval(60), providers: [provider(windows: [fiveHour(30)])])
        func settle(_ fetched: PairedClient, saved: PairedClient) -> PairedClient? {
            ClientMerge.reconciled([fetched], requested: [before], current: [before], saved: [saved]).first
        }
        XCTAssertEqual(settle(before, saved: widget), widget)
        XCTAssertEqual(settle(widget, saved: before), widget, "A newer answer still wins")
        XCTAssertEqual(settle(client(firstID, "Mac", providers: nil), saved: widget)?.snapshot, widget.snapshot)
        var moved = widget
        moved.config = CompanionConfig(localURL: "192.168.1.66:47300", remoteURL: nil, token: "fake-token")
        XCTAssertEqual(settle(before, saved: moved), before, "Another pairing's usage")
    }

    func testAClockThatWasAheadDoesNotFreezeUsage() {
        let ahead = client(firstID, "Mac", generatedAt: referenceNow.addingTimeInterval(86_400), providers: [provider(windows: [fiveHour(10)])])
        let now = client(firstID, "Mac", generatedAt: referenceNow, providers: [provider(windows: [fiveHour(51)])])
        XCTAssertEqual(ClientMerge.reconciled([now], requested: [ahead], current: [ahead], saved: [ahead]), [now])
    }

    func testAFetchKeepsARenameAndOwnerAccessMadeMeanwhile() {
        let before = client(firstID, "Client 1", providers: nil)
        var fetched = client(firstID, "studio", providers: [provider()])
        var now = before
        now.ownerDeviceID = "owner"
        let named = ClientMerge.reconciled([fetched], requested: [before], current: [now], saved: [before])[0]
        XCTAssertEqual(named.name, "studio", "The name its computer gave")
        XCTAssertEqual(named.ownerDeviceID, "owner")
        now.name = "Work Mac"
        fetched.ownerDeviceID = "old"
        XCTAssertEqual(ClientMerge.reconciled([fetched], requested: [before], current: [now], saved: [before])[0].name, "Work Mac")
    }
}
