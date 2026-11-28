package com.sahil.meterkat

import com.sahil.meterkat.domain.*
import com.sahil.meterkat.model.*
import java.time.Instant
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.runTest
import org.junit.Assert.*
import org.junit.Test

class DemoModeTest {
    private val now = Instant.parse("2026-03-04T09:30:00Z")
    private val later = now.plusSeconds(10 * 86_400L)

    private fun realClient() = ClientRecord("real", "My Mac", listOf(CompanionRoute("local", "http://192.0.2.1:7000")))

    private fun provider(state: MeterkatState, id: String) = state.providers.single { it.id == id }

    @Test
    fun sampleStateHasTheProvidersAndNumbersOfTheBrief() {
        val state = DemoData.state(now, UsagePreferences())
        assertEquals(listOf("claude", "openai", "openrouter", "copilot").sorted(), state.providers.map { it.id }.sorted())
        val claude = provider(state, "claude")
        assertEquals("max", claude.plan)
        assertEquals(32.0, claude.windows.single { it.id == "five_hour" }.percent, 0.0)
        assertEquals(75.0, claude.windows.single { it.id == "weekly" }.percent, 0.0)
        assertEquals(4.0, claude.windows.single { it.id == "weekly_fable" }.percent, 0.0)
        assertEquals("Fable weekly", claude.windows.single { it.id == "weekly_fable" }.title)
        assertEquals("pro", provider(state, "openai").plan)
        assertTrue(provider(state, "openai").windows.all { it.percent > 0 })
        assertEquals("pro+", provider(state, "copilot").plan)
        val openRouter = provider(state, "openrouter")
        assertEquals("not_signed_in", openRouter.status)
        assertNotNull(openRouter.error)
        assertTrue(openRouter.windows.isEmpty())
    }

    @Test
    fun sampleStateCarriesCostsTokensAndABreakdown() {
        val claude = provider(DemoData.state(now, UsagePreferences()), "claude")
        val cost = claude.apiCost!!
        assertTrue(cost.weekUSD > 0 && cost.monthUSD > cost.weekUSD)
        assertTrue(cost.periods!!.keys.containsAll(listOf("day", "week", "month", "all")))
        assertTrue(cost.periods!!.getValue("week").models!!.isNotEmpty())
        assertTrue(cost.periods!!.getValue("week").tokens!! > 0)
        assertTrue(claude.breakdown!!.rows.isNotEmpty())
        assertNotNull(provider(DemoData.state(now, UsagePreferences()), "openai").apiCost)
    }

    @Test
    fun everyResetIsInTheFutureAndMovesWithTheAnchor() {
        for (anchor in listOf(now, later)) {
            val state = DemoData.state(anchor, UsagePreferences())
            val resets = state.providers.flatMap { it.windows }.map { instant(it.resetsAt)!! }
            assertTrue(resets.isNotEmpty())
            assertTrue(resets.all { it > anchor })
            assertEquals(anchor.toString(), state.generatedAt)
        }
        val a = provider(DemoData.state(now, UsagePreferences()), "claude").windows.single { it.id == "weekly" }
        val b = provider(DemoData.state(later, UsagePreferences()), "claude").windows.single { it.id == "weekly" }
        assertEquals(10 * 86_400L, instant(b.resetsAt)!!.epochSecond - instant(a.resetsAt)!!.epochSecond)
    }

    @Test
    fun historyAndProjectionsDriveTheChartsAndTheNextLimitBanner() {
        val state = DemoData.state(now, UsagePreferences())
        val history = state.history!!
        for (provider in state.providers.filter { it.status == "ok" })
            for (window in provider.windows) {
                val series = history.series.single { it.provider == provider.identityKey && it.window == window.id }
                assertTrue("${provider.id}/${window.id} has too few points", series.points.size >= 10)
                assertEquals(window.percent, series.points.last()[1], 0.0)
                assertEquals(
                    "points never fall",
                    series.points.map { it[1] }.sorted(),
                    series.points.map { it[1] },
                )
                assertTrue(series.points.all { it[0] <= now.epochSecond })
            }
        val next = UsageOutlook.nextLimit(state.providers, history, now)!!
        assertEquals("claude", next.provider.id)
        assertEquals("weekly", next.window.id)
        assertTrue(next.runsOutAt < next.resetsAt)
        // The other limits are on track, so the banner is the weekly one alone.
        val others =
            state.providers.flatMap { p -> p.windows.map { p to it } }.filter { (p, w) -> !(p.id == "claude" && w.id == "weekly") }
        assertTrue(others.none { (p, w) -> UsageOutlook.projection(p, w, history, now)?.runsOutAt != null })
    }

    @Test
    fun theSampleDataHasNoRealRoutesCredentialsOrAddresses() {
        val client = DemoData.client(now)
        assertTrue(client.routes.isEmpty())
        assertNull(client.lastRoute)
        assertNull(client.deviceId)
        val json = usageJson.encodeToString(client).lowercase()
        for (word in listOf("meterkat://", "\"token\"", "http://", "https://", "bearer", "password")) assertFalse(word, json.contains(word))
        assertTrue(client.snapshot!!.providers.mapNotNull { it.account }.all { it.contains("sample") })
    }

    @Test
    fun enteringDemoOverlaysTheEmptyStateWithSampleData() {
        val demo = DemoMode()
        val empty = MeterkatState()
        assertFalse(demo.isActive(empty))
        assertSame(empty, demo.overlay(empty))
        demo.enter(empty, now)
        assertTrue(demo.isActive(empty))
        val shown = demo.overlay(empty)
        assertEquals(listOf(DemoData.CLIENT_ID), shown.clients.map { it.id })
        assertEquals(4, shown.providers.size)
    }

    @Test
    fun demoNeverMixesWithARealClient() {
        val demo = DemoMode()
        val paired = MeterkatState(clients = listOf(realClient()))
        demo.enter(paired, now)
        assertFalse("can't start with a client paired", demo.isActive(paired))
        assertSame(paired, demo.overlay(paired))

        // Started before the saved clients loaded, then one arrives: the real state wins and the
        // session is dropped, so removing the client later doesn't bring the sample data back.
        demo.enter(MeterkatState(), now)
        assertSame(paired, demo.overlay(paired))
        demo.settle(paired)
        assertFalse(demo.isActive(MeterkatState()))
        assertTrue(demo.overlay(MeterkatState()).clients.isEmpty())
    }

    @Test
    fun exitingGoesBackToTheEmptyStateAndKeepsNothing() {
        val demo = DemoMode()
        val empty = MeterkatState()
        demo.enter(empty, now)
        demo.update(UsagePreferences(remaining = true))
        demo.exit()
        assertFalse(demo.isActive(empty))
        assertSame(empty, demo.overlay(empty))
        // A second run starts from the real preferences, not from the first run's.
        demo.enter(empty, now)
        assertFalse(demo.overlay(empty).preferences.remaining)
    }

    @Test
    fun displayChoicesInDemoStayInMemory() {
        val demo = DemoMode()
        val empty = MeterkatState(preferences = UsagePreferences(graphs = true))
        demo.enter(empty, now)
        assertTrue(demo.overlay(empty).preferences.graphs)
        demo.update(UsagePreferences(graphs = true, remaining = true))
        assertTrue(demo.overlay(empty).preferences.remaining)
        assertFalse("the real preferences are untouched", empty.preferences.remaining)
    }

    @Test
    fun sampleDataIsRebuiltOnRefreshAndBeforeItsResetsPass() {
        val demo = DemoMode()
        val empty = MeterkatState()
        demo.enter(empty, now)
        demo.renewIfStale(now.plusSeconds(DemoData.LIFETIME_SECONDS - 1))
        assertEquals(now.toString(), demo.overlay(empty).generatedAt)
        val renewed = now.plusSeconds(DemoData.LIFETIME_SECONDS)
        demo.renewIfStale(renewed)
        assertEquals(renewed.toString(), demo.overlay(empty).generatedAt)
        val manual = renewed.plusSeconds(60)
        demo.refresh(manual)
        assertEquals(manual.toString(), demo.overlay(empty).generatedAt)
        // The sample data still has its earliest reset ahead when it gets rebuilt.
        val state = DemoData.state(now, UsagePreferences())
        val earliest = state.providers.flatMap { it.windows }.minOf { instant(it.resetsAt)!! }
        assertTrue(earliest > now.plusSeconds(DemoData.LIFETIME_SECONDS))
        // Refreshing or renewing while demo mode is off does nothing.
        val off = DemoMode()
        off.refresh(now)
        off.renewIfStale(now)
        assertFalse(off.isActive(empty))
    }

    @Test
    fun theFlowsFollowTheRealState() = runTest {
        val demo = DemoMode()
        val real = MutableStateFlow(MeterkatState())
        assertFalse(demo.active(real).first())
        demo.enter(real.value, now)
        assertTrue(demo.active(real).first())
        assertEquals(DemoData.CLIENT_ID, demo.view(real).first().clients.single().id)
        real.value = MeterkatState(clients = listOf(realClient()))
        assertFalse(demo.active(real).first())
        assertEquals("real", demo.view(real).first().clients.single().id)
    }
}
