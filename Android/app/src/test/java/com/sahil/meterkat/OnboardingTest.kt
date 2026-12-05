package com.sahil.meterkat

import com.sahil.meterkat.data.CompanionHttpError
import com.sahil.meterkat.data.routeFailureMessage
import com.sahil.meterkat.domain.*
import com.sahil.meterkat.domain.OnboardingStep.*
import com.sahil.meterkat.model.*
import java.net.ConnectException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import org.junit.Assert.*
import org.junit.Test

class OnboardingTest {
    private val route = CompanionRoute("local", "http://192.0.2.1:7000")

    private fun provider(id: String, status: String = "ok") =
        ProviderUsage(id, providerNames.getValue(id), status = status)

    private fun state(
        vararg providers: ProviderUsage,
        preferences: UsagePreferences = UsagePreferences(),
        reported: Boolean = true,
    ): MeterkatState {
        val snapshot = if (reported) UsageSnapshot("2026-03-04T09:30:00Z", "My Mac", null, providers.toList()) else null
        return ClientMerge.merge(
            listOf(ClientRecord("c", "My Mac", listOf(route), snapshot = snapshot)),
            preferences,
        )
    }

    @Test
    fun stepsFollowTheIPhoneOrder() {
        assertEquals(
            listOf(Welcome, Companion, Pair, Notifications, Providers, Reading),
            onboardingSteps(sdk = 34),
        )
        // The iPhone walkthrough has exactly these six, so the two can't drift apart unnoticed.
        assertEquals(6, OnboardingStep.entries.size)
    }

    @Test
    fun notificationsStepSkipsItselfBeforeAndroid13() {
        assertFalse(Notifications in onboardingSteps(sdk = 32))
        assertTrue(Notifications in onboardingSteps(sdk = 33))
        assertEquals(listOf(Welcome, Companion, Pair, Providers, Reading), onboardingSteps(sdk = 26))
    }

    @Test
    fun forwardAndBackWalkTheStepsAndStopAtTheEnds() {
        for (sdk in listOf(26, 33, 36)) {
            val steps = onboardingSteps(sdk)
            assertNull(steps.before(steps.first()))
            assertNull(steps.after(steps.last()))
            steps.zipWithNext().forEach { (a, b) ->
                assertEquals(b, steps.after(a))
                assertEquals(a, steps.before(b))
            }
        }
        // Going on from Pair lands on Providers where Notifications is skipped.
        assertEquals(Providers, onboardingSteps(sdk = 30).after(Pair))
        assertEquals(Notifications, onboardingSteps(sdk = 34).after(Pair))
        assertEquals(Pair, onboardingSteps(sdk = 30).before(Providers))
    }

    @Test
    fun buttonsUseTheIPhoneWords() {
        val undecided = NotificationStatus.NotDetermined
        assertEquals("Get started", primaryTitle(Welcome, undecided))
        assertEquals("Continue", primaryTitle(Companion, undecided))
        assertEquals("Continue", primaryTitle(Pair, undecided))
        assertEquals("Allow notifications", primaryTitle(Notifications, undecided))
        assertEquals("Continue", primaryTitle(Notifications, NotificationStatus.Allowed))
        assertEquals("Continue", primaryTitle(Notifications, NotificationStatus.Denied))
        assertEquals("Continue", primaryTitle(Providers, undecided))
        assertEquals("Open Meterkat", primaryTitle(Reading, undecided))

        assertEquals("Skip for now", secondaryTitle(Pair, paired = false, notifications = undecided))
        assertNull(secondaryTitle(Pair, paired = true, notifications = undecided))
        assertEquals("Not now", secondaryTitle(Notifications, paired = false, notifications = undecided))
        assertNull(secondaryTitle(Notifications, paired = false, notifications = NotificationStatus.Denied))
        assertNull(secondaryTitle(Welcome, paired = false, notifications = undecided))
        assertNull(secondaryTitle(Reading, paired = true, notifications = undecided))
    }

    @Test
    fun thePairStepScansUntilAComputerIsPaired() {
        val undecided = NotificationStatus.NotDetermined
        assertEquals("Scan pairing code", primaryTitle(Pair, undecided, paired = false))
        assertEquals("Continue", primaryTitle(Pair, undecided, paired = true))
        assertEquals("Get started", primaryTitle(Welcome, undecided, paired = false))
    }

    @Test
    fun beforeTheFirstFetchEveryProviderIsAFullCard() {
        val (signedIn, others) = splitProviders(state(reported = false))
        assertEquals(providerNames.keys.toList(), signedIn)
        assertTrue(others.isEmpty())
    }

    @Test
    fun signedInProvidersGetCardsAndTheRestACompactList() {
        val s =
            state(
                provider("claude"),
                provider("openai", "error"),
                provider("copilot", "not_signed_in"),
                provider("opencode", "no_plan"),
            )
        val (signedIn, others) = splitProviders(s)
        assertEquals(listOf("claude", "openai", "opencode"), signedIn)
        assertTrue("copilot" in others)
        assertTrue("gemini" in others) // not reported at all
        assertEquals(providerNames.size, signedIn.size + others.size)
    }

    @Test
    fun presetTurnsOnWhatTheComputerHasAndOffTheRest() {
        val s =
            state(
                provider("claude"),
                provider("openai", "error"),
                provider("copilot", "not_signed_in"),
                provider("opencode", "no_plan"),
            )
        val preset = presetProviders(s)!!.providers
        assertTrue(preset.getValue("claude").enabled)
        assertTrue(preset.getValue("openai").enabled) // a failed fetch is usually transient
        assertFalse(preset.getValue("copilot").enabled)
        assertFalse(preset.getValue("opencode").enabled)
        assertFalse(preset.getValue("gemini").enabled) // not reported
        assertEquals(providerNames.keys, preset.keys)
    }

    @Test
    fun presetWaitsForUsageAndNeverOverwritesChoices() {
        assertNull(presetProviders(state(reported = false)))
        val chosen =
            UsagePreferences(providers = mapOf("claude" to ProviderPreferences(enabled = false)))
        assertNull(presetProviders(state(provider("claude"), preferences = chosen)))
        assertNull(presetProviders(MeterkatState()))
    }

    @Test
    fun presetKeepsTheDisplayChoices() {
        val s = state(provider("claude"), preferences = UsagePreferences(remaining = true, graphs = true))
        val preset = presetProviders(s)!!
        assertTrue(preset.remaining)
        assertTrue(preset.graphs)
    }

    @Test
    fun resetChipsFollowEachProvidersWindows() {
        assertEquals(
            listOf("five_hour" to "5h", "weekly" to "Weekly", "weekly_fable" to "Fable"),
            resetChips("claude"),
        )
        assertEquals(listOf("monthly" to "Monthly"), resetChips("copilot"))
        assertEquals(listOf("daily" to "Daily"), resetChips("gemini"))
        assertTrue(resetChips("deepseek").isEmpty())
        assertEquals(listOf("weekly" to "Weekly"), resetChips("tokenharbor"))
        assertEquals(listOf("five_hour" to "5h", "weekly" to "Weekly"), resetChips("antigravity"))
    }

    @Test
    fun routeFailuresAreWordedBriefly() {
        assertEquals("Token rejected", routeFailureMessage(CompanionHttpError(401)))
        assertEquals("Token rejected", routeFailureMessage(CompanionHttpError(403)))
        assertEquals("HTTP 502", routeFailureMessage(CompanionHttpError(502)))
        assertEquals("Timed out", routeFailureMessage(SocketTimeoutException()))
        assertEquals("Timed out", routeFailureMessage(java.io.InterruptedIOException("timeout")))
        assertEquals("Host not found", routeFailureMessage(UnknownHostException("x")))
        assertEquals("Connection refused", routeFailureMessage(ConnectException("x")))
        assertEquals("Couldn't connect", routeFailureMessage(RuntimeException()))
    }
}
