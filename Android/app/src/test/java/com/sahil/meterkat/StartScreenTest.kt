package com.sahil.meterkat

import com.sahil.meterkat.domain.*
import com.sahil.meterkat.model.*
import java.time.Instant
import org.junit.Assert.*
import org.junit.Test

class StartScreenTest {
    private val now = Instant.parse("2026-03-04T09:30:00Z")
    private val client = ClientRecord("real", "My Mac", listOf(CompanionRoute("local", "http://192.0.2.1:7000")))

    @Test
    fun storageStillLoadingIsLoadingNotOnboarding() {
        // The repository's first state: nothing read yet, so no clients does not mean not paired.
        val unloaded = MeterkatState(loaded = false)
        assertTrue(unloaded.clients.isEmpty())
        assertEquals(StartScreen.Loading, startScreen(unloaded, demo = false))
    }

    @Test
    fun freshInstallShowsOnboardingOnceStorageHasLoaded() {
        val empty = ClientMerge.merge(emptyList(), UsagePreferences())
        assertTrue(empty.loaded)
        assertEquals(StartScreen.Onboarding, startScreen(empty, demo = false))
    }

    @Test
    fun pairedClientShowsUsageWithItsCachedSnapshot() {
        val paired = ClientMerge.merge(listOf(client), UsagePreferences())
        assertEquals(StartScreen.Usage, startScreen(paired, demo = false))
        // A refresh in flight over the cached data does not bring the loading screen back.
        assertEquals(StartScreen.Usage, startScreen(ClientMerge.merge(listOf(client), UsagePreferences(), loading = true), demo = false))
    }

    @Test
    fun onlyTheRepositorysFirstStateIsUnloaded() {
        assertTrue(MeterkatState().loaded)
        assertTrue(DemoData.state(now, UsagePreferences()).loaded)
    }

    @Test
    fun sampleDataIsAlwaysUsage() {
        val demoMode = DemoMode()
        val real = ClientMerge.merge(emptyList(), UsagePreferences())
        demoMode.enter(real, now)
        assertTrue(demoMode.isActive(real))
        assertEquals(StartScreen.Usage, startScreen(demoMode.overlay(real), demo = true))
        // Even if the sample state were asked about before storage loaded.
        assertEquals(StartScreen.Usage, startScreen(MeterkatState(loaded = false), demo = true))
    }

    @Test
    fun removingTheLastClientGoesToOnboarding() {
        val paired = ClientMerge.merge(listOf(client), UsagePreferences())
        val removed = ClientMerge.merge(emptyList(), UsagePreferences())
        assertEquals(StartScreen.Usage, startScreen(paired, demo = false))
        assertEquals(StartScreen.Onboarding, startScreen(removed, demo = false))
    }
}
