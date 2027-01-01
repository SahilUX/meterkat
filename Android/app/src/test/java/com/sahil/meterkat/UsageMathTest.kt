package com.sahil.meterkat

import com.sahil.meterkat.domain.ClientMerge
import com.sahil.meterkat.domain.UsageProjection
import com.sahil.meterkat.model.*
import java.time.Instant
import org.junit.Assert.*
import org.junit.Test

class UsageMathTest {
    private val now = Instant.parse("2026-01-01T01:00:00Z")
    private val reset = "2026-01-01T05:00:00Z"

    private fun provider(
        account: String? = "same@example.com",
        status: String = "ok",
        stale: Boolean = false,
        cost: ApiCost? = null,
        asOf: String? = null,
    ) =
        ProviderUsage(
            id = "claude",
            name = "Claude",
            account = account,
            status = status,
            stale = stale,
            windows = listOf(UsageWindow("five_hour", "limit", "Five hours", 42.0, reset, 18000)),
            apiCost = cost,
            breakdown = asOf?.let { UsageBreakdown("Usage", "five_hour", it) },
        )

    private fun client(id: String, name: String, vararg providers: ProviderUsage) =
        ClientRecord(
            id,
            name,
            listOf(CompanionRoute("local", "http://$id")),
            UsageSnapshot("2026-01-01T01:00:00Z", providers = providers.toList()),
        )

    @Test
    fun mergesSameAccountButKeepsDistinctAccountsAndSumsLocalCosts() {
        val cost1 =
            ApiCost(
                1.0,
                2.0,
                10,
                20,
                1,
                0,
                periods = mapOf("week" to CostPeriod(1.0, 10, priced = 1, unpriced = 0)),
            )
        val cost2 =
            ApiCost(
                3.0,
                4.0,
                30,
                40,
                2,
                1,
                periods = mapOf("week" to CostPeriod(2.0, 30, priced = 2, unpriced = 1)),
            )
        val state =
            ClientMerge.merge(
                listOf(
                    client("one", "One", provider(cost = cost1, asOf = "2026-01-01T00:00:00Z")),
                    client("two", "Two", provider(cost = cost2, asOf = "2026-01-01T00:30:00Z")),
                    client("three", "Three", provider(account = "other@example.com")),
                ),
                UsagePreferences(),
            )

        assertEquals(2, state.providers.size)
        val same = state.providers.single { it.account == "same@example.com" }
        assertEquals(4.0, same.apiCost?.weekUSD ?: 0.0, 0.0)
        assertEquals(40L, same.apiCost?.weekTokens)
        assertEquals("2026-01-01T00:30:00Z", same.breakdown?.asOf)
        assertEquals(
            setOf("same@example.com", "other@example.com"),
            state.providers.map { it.account }.toSet(),
        )
    }

    @Test
    fun selectsOkThenFreshThenNonStaleAndPreservesSourceHistory() {
        val selected = provider(status = "ok", stale = false)
        val notSignedIn = provider(account = null, status = "not_signed_in")
        val history =
            UsageHistory(
                "2026-01-01T01:00:00Z",
                listOf(UsageSeries("claude", "five_hour", reset, 18000, listOf(listOf(1.0, 20.0)))),
            )
        val staleClient =
            client("stale", "Stale", provider(status = "error", stale = false))
                .copy(
                    error = "offline",
                    history = history,
                )
        val freshClient = client("fresh", "Fresh", selected).copy(history = history)
        val state =
            ClientMerge.merge(
                listOf(staleClient, freshClient, client("empty", "Empty", notSignedIn)),
                UsagePreferences(),
            )

        assertEquals("fresh", state.providers.single().sourceClientId)
        assertEquals(1, state.history?.series?.size)
        assertEquals("claude|same@example.com", state.history?.series?.single()?.provider)
        assertTrue(state.error!!.contains("Stale: offline"))
    }

    @Test
    fun eachAccountGetsItsOwnHistory() {
        fun series(account: String, percent: Double) =
            UsageSeries("claude", "five_hour", reset, 18000, listOf(listOf(1.0, percent)), account = account)
        val history =
            UsageHistory(
                "2026-01-01T01:00:00Z",
                listOf(series("same@example.com", 35.0)),
                listOf(series("Two@example.com", 47.0)),
            )
        val both =
            client("one", "One", provider(), provider(account = "two@example.com"), provider(account = "three@example.com"))
                .copy(history = history)
        val merged = ClientMerge.merge(listOf(both), UsagePreferences()).history!!.series
        assertEquals(
            mapOf("claude|same@example.com" to 35.0, "claude|two@example.com" to 47.0),
            merged.associate { it.provider to it.points.single()[1] },
        )
    }

    @Test
    fun projectionRejectsResetAndSparseHistoryFallsBackToAverage() {
        val expired =
            UsageWindow(
                "w",
                label = "w",
                percent = 50.0,
                resetsAt = "2025-12-31T23:00:00Z",
                windowSeconds = 3600,
            )
        assertNull(UsageProjection.make(expired, emptyList(), now))

        val window =
            UsageWindow("w", label = "w", percent = 50.0, resetsAt = reset, windowSeconds = 18000)
        val projection =
            UsageProjection.make(window, listOf(listOf(now.epochSecond.toDouble() - 10, 60.0)), now)
        assertNotNull(projection)
        assertEquals("Average since this window started", projection?.basis)
        assertEquals(50.0, projection?.ratePerHour ?: 0.0, 0.0001)
    }

    @Test
    fun projectionUsesRecentLeastSquaresTrendAndReportsExhaustion() {
        val window =
            UsageWindow("w", label = "w", percent = 35.0, resetsAt = reset, windowSeconds = 18000)
        val points =
            listOf(
                listOf(now.epochSecond.toDouble() - 900, 20.0),
                listOf(now.epochSecond.toDouble(), 35.0),
            )

        val projection = UsageProjection.make(window, points, now)!!
        assertEquals("Recent 15 min trend", projection.basis)
        assertEquals(60.0, projection.ratePerHour, 0.0001)
        assertNotNull(projection.runsOutAt)
    }

    private val weekly =
        UsageWindow(
            "weekly",
            label = "Weekly",
            percent = 13.0,
            resetsAt = now.plusSeconds(163_440).toString(),
            windowSeconds = 604_800,
        )

    private fun reading(hoursAgo: Double, percent: Double) =
        listOf(now.epochSecond - hoursAgo * 3600, percent)

    /** 100% until [hours] ago, then a steady climb from 0 to [percent], a reading every 6 minutes. */
    private fun refilled(hours: Double, percent: Double): List<List<Double>> {
        val steps = Math.round(hours * 10).toInt()
        return (60 downTo 1).map { reading(hours + it / 10.0, 100.0) } +
            (0..steps).map { reading(hours - it / 10.0, percent * it / steps) }
    }

    @Test
    fun trendCountsFromARefillBeforeTheResetTime() {
        val projection = UsageProjection.make(weekly, refilled(3.6, 13.0), now)!!
        assertEquals(13 / 3.6, projection.ratePerHour, 0.01)
        assertEquals("Recent 222 min trend", projection.basis)
        assertEquals(24.1, (projection.runsOutAt!!.epochSecond - now.epochSecond) / 3600.0, 0.1)
    }

    @Test
    fun averageCountsFromTheRefillWhileTheTrendIsShort() {
        val projection = UsageProjection.make(weekly, refilled(1.0, 13.0), now)!!
        assertEquals(13 / 1.1, projection.ratePerHour, 0.01)
        assertEquals("Average since the limit was refilled", projection.basis)
        assertNotNull(projection.runsOutAt)
    }

    @Test
    fun whatAPartialRefillLeftIsNotUse() {
        val readings = listOf(reading(1.1, 100.0), reading(1.0, 40.0), reading(0.0, 41.0))
        val projection = UsageProjection.make(weekly.copy(percent = 41.0), readings, now)!!
        assertEquals(1 / 1.1, projection.ratePerHour, 0.01)
    }

    @Test
    fun anotherAccountForAnHourIsNotARefill() {
        for (lower in listOf(0.0, 1.0)) { // back at the percent it left, or a correction below it
            val readings =
                (0 until 60).map { reading(8 - it / 10.0, 56 + it * 0.05) } +
                    (0 until 10).map { reading(2 - it / 10.0, 12 + it * 0.1) } +
                    (0..10).map { reading(1 - it / 10.0, 59 - lower + it * 0.1) }
            val projection = UsageProjection.make(weekly.copy(percent = 60 - lower), readings, now)!!
            assertEquals("Recent 504 min trend", projection.basis)
            assertEquals(0.5, projection.ratePerHour, 0.05 + lower * 0.1)
            assertNull(projection.runsOutAt)
        }
    }

    @Test
    fun oneBadReadingIsNotARefill() {
        for (level in listOf(60.0, 3.0)) {
            val readings = (0..80).map { reading((80 - it) / 10.0, if (it == 79) 0.0 else level) }
            val projection = UsageProjection.make(weekly.copy(percent = level), readings, now)!!
            assertEquals("Recent 504 min trend", projection.basis)
            assertEquals(0.0, projection.ratePerHour, 1e-9)
        }
    }

    @Test
    fun aSmallCorrectionIsNotARefill() {
        val readings =
            (0..80).map { reading((80 - it) / 10.0, if (it == 40) 24.85 else 20 + it * 0.25) }
        val projection = UsageProjection.make(weekly.copy(percent = 40.0), readings, now)!!
        assertEquals("Recent 504 min trend", projection.basis)
        assertEquals(2.5, projection.ratePerHour, 0.2)
    }

    @Test
    fun companionPredictionNamesTheRefill() {
        val data = UsagePredictionData(13.0, 11.8, 549.0, null, "window_average", 66.0, "2026-01-01T00:00:00Z")
        assertEquals("Average since the limit was refilled", UsageProjection.from(data, weekly, now)?.basis)
        assertEquals(
            "Average since this window started",
            UsageProjection.from(data.copy(cycleStartedAt = null), weekly, now)?.basis,
        )
    }

    @Test
    fun resolvesBlankAccountFromKnownAccount() {
        val known = provider(account = "Known@Example.com")
        val blank = provider(account = " ")
        val state =
            ClientMerge.merge(
                listOf(client("known", "Known", known), client("blank", "Blank", blank)),
                UsagePreferences(),
            )

        assertEquals(1, state.providers.size)
        assertEquals("Known@Example.com", state.providers.single().account)
    }

    @Test
    fun matchesHistoryWhenResetTimestampHasZeroFraction() {
        val window = provider().windows.single()
        val history =
            UsageHistory(
                "2026-01-01T01:00:00.000Z",
                listOf(
                    UsageSeries(
                        "claude",
                        "five_hour",
                        "2026-01-01T05:00:00.000Z",
                        18000,
                        listOf(listOf(now.epochSecond.toDouble(), 35.0)),
                    )
                ),
            )
        val state =
            ClientMerge.merge(
                listOf(client("one", "One", provider()).copy(history = history)),
                UsagePreferences(),
            )

        assertEquals(1, state.history?.series?.size)
        assertEquals("claude|same@example.com", state.history?.series?.single()?.provider)
        assertEquals(
            window.resetsAt,
            state.history?.series?.single()?.resetsAt?.removeSuffix(".000Z") + "Z",
        )
    }

    @Test
    fun unknownAccountsStaySeparateWhenSeveralKnownAccountsPreventResolution() {
        val state =
            ClientMerge.merge(
                listOf(
                    client("one", "One", provider(account = "first@example.test")),
                    client("two", "Two", provider(account = "second@example.test")),
                    client("three", "Three", provider(account = null)),
                    client("four", "Four", provider(account = " ")),
                ),
                UsagePreferences(),
            )
        assertEquals(4, state.providers.size)
        assertEquals(4, state.providers.map { it.identityKey }.distinct().size)
    }

    @Test
    fun reportedPercentShowsUsageOverTheLimit() {
        val window = UsageWindow("w", label = "w", percent = 112.0, resetsAt = reset, windowSeconds = 18000)
        assertEquals(112.0, window.reportedPercent(now), 0.0)
        assertEquals(100.0, window.effectivePercent(now), 0.0)
        val passed = UsageWindow("w", label = "w", percent = 112.0, resetsAt = "2026-01-01T00:00:00Z", windowSeconds = 18000)
        assertEquals(0.0, passed.reportedPercent(now), 0.0)
    }

    private fun labelled(name: String?, identity: String, percent: Double) =
        provider(account = name).copy(
            accountIdentity = identity,
            windows = listOf(UsageWindow("five_hour", "limit", "Five hours", percent, reset, 18000)),
        )

    private fun percents(vararg clients: ClientRecord) =
        ClientMerge.merge(clients.toList(), UsagePreferences()).providers.associate { it.account to it.windows[0].percent }

    @Test
    fun theSameLabelForTwoKeysStaysTwoAccounts() {
        assertEquals(
            mapOf("default" to 10.0, "work" to 20.0, "default (Mini)" to 30.0, "Work (Mini)" to 40.0),
            percents(
                client("a", "Mac", labelled("default", "k1", 10.0), labelled("work", "k2", 20.0)),
                client("b", "Mini", labelled("default", "k3", 30.0), labelled("Work", "k4", 40.0)),
            ),
        )
        assertEquals(
            mapOf(null to 1.0, "Mini" to 2.0),
            percents(client("a", "Mac", labelled(null, "k1", 1.0)), client("b", "Mini", labelled(null, "k2", 2.0))),
        )
    }

    @Test
    fun oneKeyOnTwoComputersIsOneAccountWhateverItsLabels() {
        assertEquals(
            mapOf("default" to 10.0, "work" to 20.0),
            percents(
                client("a", "Mac", labelled("default", "k1", 10.0), labelled("work", "k2", 20.0)),
                client("b", "Mini", labelled(null, "k2", 20.0)),
            ),
        )
    }

    /** What a widget set to [key] shows after each step, with the names kept in between. */
    private fun widget(key: String, vararg steps: List<ClientRecord>): List<Double?> {
        var names = AccountNames()
        return steps.map { clients ->
            val state = ClientMerge.merge(clients, UsagePreferences(), accountNames = names)
            names = state.accountNames
            state.providers.find { it.answersTo(key) }?.windows?.first()?.percent
        }
    }

    @Test
    fun aChosenAccountStaysTheSameOne() {
        val mac = client("a", "Mac", labelled("default", "k1", 10.0), labelled("work", "k2", 20.0))
        val mini = client("b", "Mini", labelled("default", "k3", 30.0), labelled("personal", "k1", 10.0))
        val chosen = "${provider().id}|default"
        assertEquals(List(5) { 10.0 }, widget(chosen, listOf(mac), listOf(mac, mini), listOf(mini, mac), listOf(mini), listOf(mini, mac)))
        val other = client("b", "Mini", labelled("default", "k3", 30.0))
        assertEquals(listOf(10.0, 10.0, null, 10.0), widget(chosen, listOf(mac), listOf(other, mac), listOf(other), listOf(mac)))
        val replaced = client("a", "Mac", labelled("default", "k1", 10.0), labelled("work", "k9", 90.0))
        assertEquals(listOf(20.0, 90.0), widget("${provider().id}|work", listOf(mac), listOf(replaced)))
    }

    @Test
    fun anUnnamedKeyIsOneAccountAndKeepsItsWidgetKey() {
        val mac = client("a", "Mac", labelled(null, "k1", 1.0))
        val mini = client("b", "Mini", labelled(null, "k1", 1.0))
        val other = client("b", "Mini", labelled(null, "k2", 2.0))
        val key = "${provider().id}|unknown@"
        assertEquals(1, ClientMerge.merge(listOf(mac, mini), UsagePreferences()).providers.size)
        assertEquals(listOf(1.0, 1.0, 1.0), widget(key + "a", listOf(mac), listOf(mac, other), listOf(other, mac)))
        assertEquals(1.0, widget(key + "b", listOf(mac, mini)).single())
        // The key both had is replaced on one of them.
        val replaced = client("a", "Mac", labelled(null, "k2", 2.0))
        assertEquals(listOf(null, 2.0), widget("${provider().id}|mac", listOf(mac, mini), listOf(replaced, mini)))
        assertEquals(listOf(1.0, 1.0), widget(key + "b", listOf(mac, mini), listOf(replaced, mini)))
        // An account that had no identity while it was the only one.
        val alone = client("a", "Mac", labelled(null, "", 1.0).copy(accountIdentity = null))
        val first = client("a", "Mac", labelled("default", "m1", 1.0), labelled("~/work", "m2", 2.0))
        assertEquals(listOf(1.0, 1.0), widget(key + "a", listOf(alone), listOf(first)))
        val named = client("a", "Mac", labelled("default", "k1", 1.0), labelled("work", "k2", 2.0))
        assertEquals(listOf(1.0, 1.0), widget(key + "a", listOf(mac), listOf(named)))
    }

    @Test
    fun anOlderComputersLabelIsNotTakenForAnotherKey() {
        val old = client("a", "Old", provider(account = "work").copy(windows = labelled(null, "", 50.0).windows))
        val new = client("b", "New", labelled("work", "k2", 20.0))
        assertEquals(mapOf("work (Old)" to 50.0, "work" to 20.0), percents(new, old))
        assertEquals(mapOf("work (Old)" to 50.0, "work" to 20.0), percents(old, new))
    }
}
