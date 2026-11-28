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

    private fun fresh(clients: List<ClientRecord> = emptyList(), done: Boolean = false) =
        ClientMerge.merge(clients, UsagePreferences(), onboardingDone = done)

    @Test
    fun freshInstallShowsOnboardingOnceStorageHasLoaded() {
        val empty = fresh()
        assertTrue(empty.loaded)
        assertEquals(StartScreen.Onboarding, startScreen(empty, demo = false))
    }

    @Test
    fun finishedOnboardingNeverComesBack() {
        // Nothing is paired, but onboarding is done: the single "Pair your computer" screen.
        assertEquals(StartScreen.NotPaired, startScreen(fresh(done = true), demo = false))
        assertEquals(StartScreen.NotPaired, startScreen(fresh(done = true), demo = false, walkthroughInProgress = false))
    }

    @Test
    fun aPairedPhoneNeverShowsOnboardingEvenIfTheFlagIsMissing() {
        // A phone paired before the flag existed has no stored flag.
        assertEquals(StartScreen.Usage, startScreen(fresh(listOf(client), done = false), demo = false))
    }

    @Test
    fun pairingDuringTheWalkthroughDoesNotEndIt() {
        val paired = fresh(listOf(client), done = true)
        assertEquals(StartScreen.Onboarding, startScreen(paired, demo = false, walkthroughInProgress = true))
        assertEquals(StartScreen.Usage, startScreen(paired, demo = false, walkthroughInProgress = false))
    }

    @Test
    fun theSplashFixHoldsForOnboardingToo() {
        // Until storage has loaded nothing is shown, even for a walkthrough that is in progress.
        val unloaded = MeterkatState(loaded = false, onboardingDone = false)
        assertEquals(StartScreen.Loading, startScreen(unloaded, demo = false))
        assertEquals(StartScreen.Loading, startScreen(unloaded, demo = false, walkthroughInProgress = true))
    }

    @Test
    fun anUnstoredStateDefaultsToDone() {
        // Only the repository reports "not done"; a state built anywhere else never shows onboarding.
        assertTrue(MeterkatState().onboardingDone)
        assertTrue(DemoData.state(now, UsagePreferences()).onboardingDone)
        assertTrue(ClientMerge.merge(emptyList(), UsagePreferences()).onboardingDone)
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
        val real = fresh()
        demoMode.enter(real, now)
        assertTrue(demoMode.isActive(real))
        assertEquals(StartScreen.Usage, startScreen(demoMode.overlay(real), demo = true))
        // Also while a walkthrough is still marked in progress.
        assertEquals(StartScreen.Usage, startScreen(real, demo = true, walkthroughInProgress = true))
        // Even if the sample state were asked about before storage loaded.
        assertEquals(StartScreen.Usage, startScreen(MeterkatState(loaded = false), demo = true))
    }

    @Test
    fun removingTheLastClientGoesToTheNotPairedScreen() {
        val paired = ClientMerge.merge(listOf(client), UsagePreferences())
        val removed = ClientMerge.merge(emptyList(), UsagePreferences())
        assertEquals(StartScreen.Usage, startScreen(paired, demo = false))
        assertEquals(StartScreen.NotPaired, startScreen(removed, demo = false))
    }
}
