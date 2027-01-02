package com.sahil.meterkat.background

import com.sahil.meterkat.background.AlertSimulation.Companion.A
import com.sahil.meterkat.background.AlertSimulation.Companion.B
import com.sahil.meterkat.background.AlertSimulation.Companion.C
import com.sahil.meterkat.background.AlertSimulation.Companion.START
import com.sahil.meterkat.background.AlertSimulation.Companion.WEEK_END
import com.sahil.meterkat.model.AccountPreferences
import com.sahil.meterkat.model.ProviderPreferences
import com.sahil.meterkat.model.ProviderUsage
import com.sahil.meterkat.model.UsageSnapshot
import com.sahil.meterkat.model.UsageWindow
import java.util.Random
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The iPhone's `AlertRulesTests` has the same scenarios under the same names. */
class AlertScenarioTest {
    private val x = "x@example.com"
    private val y = "y@example.com"
    private val day = 86_400L

    /** Refreshes and checks how many alerts sound and how many warnings are left. */
    private fun AlertSimulation.check(time: Long, sounds: Int, onScreen: Int, message: String = "") {
        assertEquals("sounds $message", sounds, refresh(time).size)
        assertEquals("on screen $message", onScreen, screen.size)
    }

    // Who may end a warning

    @Test
    fun computersWithoutAccountsDoNotSpeakForEachOther() {
        val sim = AlertSimulation(A, B)
        sim.report(A, 90.0, id = "openrouter", fetched = 0)
        sim.report(B, 10.0, id = "openrouter", fetched = 0)
        sim.check(0, sounds = 1, onScreen = 1)
        for (time in listOf(1000L, 2000L, 3000L)) {
            sim.offline = setOf(A)
            sim.report(B, 10.0, id = "openrouter", fetched = time)
            sim.check(time, sounds = 0, onScreen = 1, "asleep")
            sim.offline = emptySet()
            sim.report(A, 90.0, id = "openrouter", fetched = time + 500)
            sim.check(time + 500, sounds = 0, onScreen = 1, "back")
        }
        sim.report(A, 10.0, id = "openrouter", fetched = 5000)
        sim.check(5000, sounds = 0, onScreen = 0)
        sim.report(A, 90.0, id = "openrouter", fetched = 6000)
        sim.check(6000, sounds = 1, onScreen = 1)
    }

    @Test
    fun aFailedReadingWithoutAnAccountKeepsTheWarningUntilItsCycleEnds() {
        for (status in listOf("error", "not_signed_in")) {
            val sim = AlertSimulation(A)
            sim.report(A, 90.0, x, fetched = 0)
            sim.check(0, sounds = 1, onScreen = 1)
            sim.report(A, null, fetched = 100, status = status)
            sim.check(100, sounds = 0, onScreen = 1, status)
            sim.report(A, 90.0, x, fetched = 200)
            sim.check(200, sounds = 0, onScreen = 1, status)
            sim.report(A, null, fetched = 300, status = status)
            sim.check(WEEK_END + 300, sounds = 0, onScreen = 0, status)
        }
    }

    // Accounts with settings of their own

    @Test
    fun aHiddenAccountIsSilentAndItsWarningGoes() {
        val sim = AlertSimulation(A, B)
        sim.report(A, 90.0, x, fetched = 0)
        sim.report(B, 90.0, y, fetched = 0)
        sim.check(0, sounds = 2, onScreen = 2)
        sim.accounts = mapOf("claude|$y" to AccountPreferences(shown = false))
        sim.check(100, sounds = 0, onScreen = 1)
        assertEquals("meterkat.limit.claude|$x.weekly", sim.screen.single().tag)
        assertTrue(AlertRules.keepsResetAlarm("claude|$x", "five_hour", 0, sim.state, START))
        assertFalse(AlertRules.keepsResetAlarm("claude|$y", "five_hour", 0, sim.state, START))
    }

    @Test
    fun aHiddenOnlyAccountIsShownSoItsWarningStays() {
        val sim = AlertSimulation(B)
        sim.accounts = mapOf("claude|$y" to AccountPreferences(shown = false))
        sim.report(B, 90.0, y, fetched = 0)
        sim.check(0, sounds = 1, onScreen = 1)
        sim.check(100, sounds = 0, onScreen = 1)
        assertTrue(AlertRules.keepsResetAlarm("claude|$y", "five_hour", 0, sim.state, START))
    }

    @Test
    fun theFirstOfSeveralAccountsIsNotAnUnknownOne() {
        fun AlertSimulation.accounts(vararg accounts: Triple<String?, Double, Long>) =
            snapshot(
                A,
                UsageSnapshot(
                    START.toString(),
                    providers =
                        accounts.map { (name, percent, fetched) ->
                            ProviderUsage(
                                "openrouter",
                                "OpenRouter",
                                account = name,
                                accountIdentity = "key-$name",
                                status = "ok",
                                fetchedAt = START.plusSeconds(fetched).toString(),
                                windows =
                                    listOf(UsageWindow("weekly", "weekly", "Weekly", percent, START.plusSeconds(WEEK_END).toString())),
                            )
                        },
                ),
            )
        for (first in listOf(null, "default")) {
            for (swapped in listOf(false, true)) {
                val sim = AlertSimulation(A)
                for (time in 0L until 500L step 100) {
                    val accounts = listOf(Triple(first, 90.0, time), Triple("work", 10.0, time + 5))
                    sim.accounts(*(if (swapped) accounts.reversed() else accounts).toTypedArray())
                    sim.check(time + 10, sounds = if (time == 0L) 1 else 0, onScreen = 1, "$first $swapped $time")
                }
                sim.accounts(Triple(first, 10.0, 600L), Triple("work", 10.0, 600L))
                sim.check(600, sounds = 0, onScreen = 0)
            }
            val both = AlertSimulation(A)
            both.accounts(Triple(first, 90.0, 0L), Triple("work", 90.0, 0L))
            both.check(0, sounds = 2, onScreen = 2, "two known accounts")
        }
    }

    @Test
    fun anAccountUsesItsOwnAlerts() {
        val sim = AlertSimulation(A, B)
        sim.accounts =
            mapOf(
                "claude|$x" to AccountPreferences(alerts = ProviderPreferences(limitThreshold = 95.0, resetWindows = emptySet())),
                "claude|$y" to AccountPreferences(alerts = ProviderPreferences(limitThreshold = 50.0)),
            )
        sim.report(A, 90.0, x, fetched = 0)
        sim.report(B, 60.0, y, fetched = 0)
        sim.check(0, sounds = 1, onScreen = 1)
        assertEquals("meterkat.limit.claude|$y.weekly", sim.screen.single().tag)
        assertFalse(AlertRules.keepsResetAlarm("claude|$x", "five_hour", 0, sim.state, START))
        sim.report(A, 96.0, x, fetched = 100)
        sim.report(B, 40.0, y, fetched = 100)
        sim.check(100, sounds = 1, onScreen = 1, "each against its own threshold")
        sim.accounts = mapOf("claude|$x" to AccountPreferences(alerts = ProviderPreferences(limitAlerts = false)))
        sim.check(200, sounds = 0, onScreen = 0, "its own alerts are off")
    }

    @Test
    fun onlyACurrentReadingCountsAsARefill() {
        val sim = AlertSimulation(A)
        sim.report(A, 90.0, x, fetched = 0)
        sim.check(0, sounds = 1, onScreen = 1)
        sim.report(A, 0.0, x, fetched = 100, stale = true)
        sim.check(100, sounds = 0, onScreen = 1)
        sim.report(A, 0.0, x, fetched = 200, status = "error")
        sim.check(200, sounds = 0, onScreen = 1)
        sim.report(A, 90.0, x, fetched = 300)
        sim.check(300, sounds = 0, onScreen = 1)
    }

    @Test
    fun anOlderReadingIsNotARefill() {
        val sim = AlertSimulation(A, B)
        sim.report(A, 85.0, x, fetched = 0)
        sim.report(B, 60.0, x, fetched = -3600)
        sim.check(0, sounds = 1, onScreen = 1)
        sim.report(A, 86.0, x, fetched = 600)
        sim.check(600, sounds = 0, onScreen = 1)
        sim.offline = setOf(A)
        sim.check(700, sounds = 0, onScreen = 1)
        // Newer than the alert, but older than the reading that confirmed it.
        sim.report(B, 60.0, x, fetched = 300)
        sim.check(800, sounds = 0, onScreen = 1)
        sim.report(B, 60.0, x, fetched = 900)
        sim.check(900, sounds = 0, onScreen = 0)
    }

    @Test
    fun aDaysOldReadingAfterALongSleepIsNotARefill() {
        val sim = AlertSimulation(A, B)
        sim.report(A, 85.0, x, fetched = 0)
        sim.report(B, 60.0, x, fetched = -2 * day)
        sim.offline = setOf(B)
        sim.check(0, sounds = 1, onScreen = 1)
        sim.offline = setOf(A)
        sim.check(100, sounds = 0, onScreen = 1, "the last reading, not marked stale")
        sim.report(B, 86.0, x, fetched = 200)
        sim.check(200, sounds = 0, onScreen = 1, "a new one")
        sim.report(B, 60.0, x, fetched = 300)
        sim.check(300, sounds = 0, onScreen = 0, "a refill")
    }

    @Test
    fun aPartialReadingKeepsTheWarning() {
        for (reset in listOf(null, WEEK_END)) {
            val sim = AlertSimulation(A, B)
            sim.report(A, 90.0, x, reset = reset, fetched = 0)
            sim.report(B, 10.0, y, fetched = 0)
            sim.check(0, sounds = 1, onScreen = 1)
            sim.report(A, null, x, fetched = 100)
            sim.check(100, sounds = 0, onScreen = 1, "window missing")
            sim.report(A, null, fetched = 200, status = "error")
            sim.check(200, sounds = 0, onScreen = 1, "account hidden by another one")
            sim.snapshot(A, null)
            sim.check(300, sounds = 0, onScreen = 1, "no snapshot yet")
            sim.report(A, 90.0, x, reset = reset, fetched = 400)
            sim.check(400, sounds = 0, onScreen = 1, "back")
        }
    }

    @Test
    fun aComputerWithoutAnAccountDoesNotEndAnotherAccountsWarning() {
        val sim = AlertSimulation(A, B)
        sim.report(A, 90.0, x, fetched = 0)
        sim.report(B, 10.0, fetched = 0)
        sim.check(0, sounds = 1, onScreen = 1)
        sim.offline = setOf(A)
        // `ClientMerge` shows this reading under the only known account.
        sim.report(B, 10.0, fetched = 100)
        sim.check(100, sounds = 0, onScreen = 1)
    }

    @Test
    fun removingTheComputerOrTurningAlertsOffClearsTheWarning() {
        val sim = AlertSimulation(A, B)
        sim.report(A, 90.0, x, fetched = 0)
        sim.report(B, null, fetched = 0, status = "not_signed_in")
        sim.check(0, sounds = 1, onScreen = 1)
        val removed = sim.copy()
        removed.clients = sim.clients.drop(1)
        removed.check(100, sounds = 0, onScreen = 0)
        val shared = sim.copy()
        shared.report(B, 90.0, x, fetched = 100)
        shared.clients = shared.clients.drop(1)
        shared.check(100, sounds = 0, onScreen = 1, "another computer has the account")
        val disabled = sim.copy()
        disabled.settings = disabled.settings.copy(enabled = false)
        disabled.check(100, sounds = 0, onScreen = 0)
        val silent = sim.copy()
        silent.settings = silent.settings.copy(limitAlerts = false)
        silent.check(100, sounds = 0, onScreen = 0)
        val none = sim.copy()
        none.clients = emptyList()
        none.check(100, sounds = 0, onScreen = 0)
        assertTrue(none.fired.isEmpty())
    }

    @Test
    fun removingOneComputerKeepsTheOthersWarnings() {
        for (account in listOf(y, null)) {
            val sim = AlertSimulation(A, B)
            sim.report(A, 90.0, x, fetched = 0)
            sim.report(B, 90.0, account, reset = WEEK_END + 4000, fetched = 0)
            sim.offline = setOf(A)
            sim.check(0, sounds = 1, onScreen = 1)
            sim.offline = setOf(B)
            sim.check(1, sounds = 1, onScreen = 2)
            val other = sim.screen[0]
            sim.clients = sim.clients.drop(1)
            sim.check(2, sounds = 0, onScreen = 1, "the other one is offline")
            assertEquals(listOf(other), sim.screen)
            sim.offline = emptySet()
            sim.check(3, sounds = 0, onScreen = 1, "the other one answers")
            assertEquals(listOf(other), sim.screen)
        }
        // The computer left has never answered.
        val sim = AlertSimulation(A, B)
        sim.report(A, 90.0, x, fetched = 0)
        sim.check(0, sounds = 1, onScreen = 1)
        sim.clients = sim.clients.drop(1)
        sim.check(1, sounds = 0, onScreen = 0)
    }

    @Test
    fun removingAComputerDoesNotMakeASilentOneAlert() {
        for ((first, second) in listOf(null to x, x to null)) {
            for (isOffline in listOf(false, true)) {
                val sim = AlertSimulation(A, B)
                sim.report(A, 85.0, first, fetched = 0)
                sim.check(0, sounds = 1, onScreen = 1)
                sim.offline = setOf(A)
                sim.report(B, 85.0, second, reset = WEEK_END + 2, fetched = 100)
                sim.check(100, sounds = 0, onScreen = 1)
                sim.offline = if (isOffline) setOf(B) else emptySet()
                sim.clients = sim.clients.drop(1)
                val message = "$first $second $isOffline"
                sim.check(200, sounds = 0, onScreen = 0, message)
                sim.offline = emptySet()
                sim.report(B, 86.0, second, reset = WEEK_END + 2, fetched = 300)
                sim.check(300, sounds = 0, onScreen = 0, message)
                sim.report(B, 10.0, second, reset = WEEK_END + 2, fetched = 400)
                sim.check(400, sounds = 0, onScreen = 0, message)
                sim.report(B, 86.0, second, reset = WEEK_END + 2, fetched = 500)
                sim.check(500, sounds = 1, onScreen = 1, message)
            }
        }
        // Below the threshold, the other one wasn't silent because of the alert.
        val sim = AlertSimulation(A, B)
        sim.report(A, 85.0, fetched = 0)
        sim.report(B, 79.0, x, fetched = 0)
        sim.check(0, sounds = 1, onScreen = 1)
        sim.clients = sim.clients.drop(1)
        sim.check(100, sounds = 0, onScreen = 0)
        sim.report(B, 85.0, x, fetched = 200)
        sim.check(200, sounds = 1, onScreen = 1)
        // Without its reset time, nothing tells that the other one is on the same login.
        val unmatched = AlertSimulation(A, B)
        unmatched.report(A, 85.0, fetched = 0)
        unmatched.report(B, 85.0, x, reset = null, fetched = 0)
        unmatched.offline = setOf(B)
        unmatched.check(0, sounds = 1, onScreen = 1)
        unmatched.clients = unmatched.clients.drop(1)
        unmatched.check(100, sounds = 0, onScreen = 0)
        unmatched.offline = emptySet()
        unmatched.check(200, sounds = 1, onScreen = 1)
    }

    // When it ends

    @Test
    fun aWarningWithoutAResetTimeEnds() {
        for (status in listOf("not_signed_in", "error")) {
            val sim = AlertSimulation(A)
            sim.report(A, 90.0, x, reset = null, fetched = 0)
            sim.check(0, sounds = 1, onScreen = 1)
            sim.report(A, null, x, fetched = 100, status = status)
            sim.check(30 * day, sounds = 0, onScreen = 1, status)
            sim.check(31 * day, sounds = 0, onScreen = 0, status)
        }
        for (account in listOf(x, null)) {
            val sim = AlertSimulation(A)
            sim.report(A, 90.0, account, reset = null, fetched = 0)
            sim.check(0, sounds = 1, onScreen = 1)
            sim.report(A, null, account, fetched = 100, status = "no_plan")
            sim.check(100, sounds = 0, onScreen = 0, "no plan")
        }
        // Still over after a month: the warning goes, and nothing sounds again.
        val sim = AlertSimulation(A)
        for (round in 0L..40L) {
            sim.report(A, 90.0, x, reset = null, fetched = round * day)
            sim.check(round * day, sounds = if (round == 0L) 1 else 0, onScreen = if (round < 31) 1 else 0)
        }
    }

    @Test
    fun aResetTimeThatMovesLaterDoesNotAlertTwice() {
        val sim = AlertSimulation(A)
        sim.report(A, 90.0, x, reset = 1000, fetched = 0)
        sim.check(0, sounds = 1, onScreen = 1)
        sim.report(A, 90.0, x, reset = 1200, fetched = 1001)
        sim.check(1001, sounds = 0, onScreen = 1)
        sim.check(1299, sounds = 0, onScreen = 1)
        sim.report(A, 2.0, x, reset = 1200 + 7 * day, fetched = 1300)
        sim.check(1300, sounds = 0, onScreen = 0)
    }

    @Test
    fun aResetTimeThatJumpsAndComesBackKeepsAWarning() {
        val sim = AlertSimulation(A)
        sim.report(A, 90.0, x, fetched = 0)
        sim.check(0, sounds = 1, onScreen = 1)
        sim.report(A, 90.0, x, reset = WEEK_END + 400, fetched = 100)
        sim.check(100, sounds = 1, onScreen = 1, "another cycle")
        sim.report(A, 90.0, x, fetched = 200)
        sim.check(200, sounds = 0, onScreen = 1, "back")
        sim.report(A, 77.0, x, reset = WEEK_END + 900, fetched = 300)
        sim.check(300, sounds = 0, onScreen = 1, "nothing to replace it")
    }

    @Test
    fun smallDriftsOfTheResetTimeDoNotAlert() {
        val sim = AlertSimulation(A)
        sim.report(A, 90.0, x, fetched = 0)
        sim.check(0, sounds = 1, onScreen = 1)
        for (drift in listOf(100L, 200L, 300L, -300L)) {
            sim.report(A, 90.0, x, reset = WEEK_END + drift, fetched = 10 + kotlin.math.abs(drift))
            sim.check(400, sounds = 0, onScreen = 1)
        }
        sim.report(A, 90.0, x, reset = WEEK_END + 301, fetched = 500)
        sim.check(500, sounds = 1, onScreen = 1)
    }

    // Refills

    @Test
    fun aRefillAlertsAgainButASmallDipDoesNot() {
        val steps =
            listOf(Triple(80.0, 1, 1), Triple(75.1, 0, 1), Triple(81.0, 0, 1), Triple(75.0, 0, 0), Triple(81.0, 1, 1))
        for (reset in listOf(WEEK_END, null)) {
            val sim = AlertSimulation(A)
            steps.forEachIndexed { step, (percent, sounds, onScreen) ->
                sim.report(A, percent, x, reset = reset, fetched = step.toLong())
                sim.check(step.toLong(), sounds, onScreen, "$percent%")
            }
        }
    }

    @Test
    fun movingTheThresholdUpAndBackKeepsTheWarning() {
        val sim = AlertSimulation(A)
        sim.report(A, 85.0, x, fetched = 0)
        sim.check(0, sounds = 1, onScreen = 1)
        listOf(95.0, 80.0, 95.0, 80.0).forEachIndexed { index, threshold ->
            val time = index + 1L
            sim.settings = sim.settings.copy(limitThreshold = threshold)
            sim.report(A, 85.0, x, fetched = time)
            sim.check(time, sounds = 0, onScreen = 1, "$threshold")
        }
    }

    @Test
    fun loweringTheThresholdNeverAlertsOnFallingUsage() {
        val sim = AlertSimulation(A)
        sim.settings = sim.settings.copy(limitThreshold = 95.0)
        sim.report(A, 96.0, x, fetched = 0)
        sim.check(0, sounds = 1, onScreen = 1)
        sim.settings = sim.settings.copy(limitThreshold = 80.0)
        sim.report(A, 88.0, x, fetched = 1)
        sim.check(1, sounds = 0, onScreen = 1)
    }

    @Test
    fun aHigherThresholdReplacesTheWarning() {
        val sim = AlertSimulation(A)
        sim.report(A, 85.0, x, fetched = 0)
        sim.check(0, sounds = 1, onScreen = 1)
        sim.settings = sim.settings.copy(limitThreshold = 95.0)
        sim.report(A, 96.0, x, fetched = 1)
        sim.check(1, sounds = 1, onScreen = 1)
    }

    // One limit, one alert

    @Test
    fun oneReadingWithoutAResetTimeOrAccountDoesNotAlertAgain() {
        val readings =
            listOf(x to WEEK_END, x to null, x to WEEK_END, null to WEEK_END, null to null, x to WEEK_END)
        val sim = AlertSimulation(A)
        readings.forEachIndexed { step, (account, reset) ->
            sim.report(A, 90.0, account, reset = reset, fetched = step.toLong())
            sim.check(step.toLong(), sounds = if (step == 0) 1 else 0, onScreen = 1, "$step")
        }
        // The other way round: the account and the reset time arrive after the alert.
        val late = AlertSimulation(A)
        readings.reversed().drop(1).forEachIndexed { step, (account, reset) ->
            late.report(A, 90.0, account, reset = reset, fetched = step.toLong())
            late.check(step.toLong(), sounds = if (step == 0) 1 else 0, onScreen = 1, "late $step")
        }
        late.report(A, 10.0, x, fetched = 100)
        late.check(100, sounds = 0, onScreen = 0)
    }

    @Test
    fun differentAccountsAndProvidersAlertSeparately() {
        for (reset in listOf(WEEK_END, null)) {
            val sim = AlertSimulation(A, B)
            sim.report(A, 90.0, x, reset = reset, fetched = 0)
            sim.report(B, 10.0, y, reset = reset, fetched = 0)
            sim.check(0, sounds = 1, onScreen = 1)
            sim.report(B, 90.0, y, reset = reset, fetched = 1)
            sim.check(1, sounds = 1, onScreen = 2, "another account")
            sim.report(A, 10.0, x, reset = reset, fetched = 2)
            sim.check(2, sounds = 0, onScreen = 1, "only its own")
            sim.report(A, 90.0, id = "openai", reset = reset, fetched = 3)
            sim.check(3, sounds = 1, onScreen = 2, "another provider")
        }
        // An unknown account on another computer may be a different one.
        val sim = AlertSimulation(A, B)
        sim.report(A, 90.0, x, fetched = 0)
        sim.check(0, sounds = 1, onScreen = 1)
        sim.offline = setOf(A)
        sim.report(B, 90.0, reset = WEEK_END + 4000, fetched = 1)
        sim.check(1, sounds = 1, onScreen = 2)
    }

    @Test
    fun twoComputersOnOneLoginAlertOnce() {
        for ((first, second) in listOf(null to x, x to null)) {
            val sim = AlertSimulation(A, B)
            sim.report(A, 85.0, account = first, fetched = 0)
            sim.check(0, sounds = 1, onScreen = 1)
            sim.offline = setOf(A)
            sim.report(B, 85.0, account = second, reset = WEEK_END + 2, fetched = 100)
            sim.check(100, sounds = 0, onScreen = 1, "$first $second")
            sim.offline = emptySet()
            sim.report(A, 10.0, account = first, fetched = 200)
            sim.report(B, 10.0, account = second, reset = WEEK_END + 2, fetched = 200)
            sim.check(200, sounds = 0, onScreen = 0, "refill")
        }
    }

    @Test
    fun alertsDueTogetherSoundOncePerAccount() {
        for (accounts in listOf(listOf(null, x, y), listOf(x, null, y), listOf(x, y, null))) {
            val sim = AlertSimulation(A, B, C)
            listOf(A, B, C).zip(accounts).forEach { (computer, account) -> sim.report(computer, 90.0, account, fetched = 0) }
            sim.check(0, sounds = 2, onScreen = 2)
            assertFalse(sim.screen.any { "unknown" in it.tag })
            sim.check(100, sounds = 0, onScreen = 2)
        }
    }

    @Test
    fun withoutBothResetTimesAnotherComputerAlertsSeparately() {
        for ((first, second) in listOf(WEEK_END to null, null to WEEK_END)) {
            val sim = AlertSimulation(A, B)
            sim.report(A, 90.0, account = x, reset = first, fetched = 0)
            sim.check(0, sounds = 1, onScreen = 1)
            sim.offline = setOf(A)
            sim.report(B, 90.0, reset = second, fetched = 100)
            sim.check(100, sounds = 1, onScreen = 2)
        }
    }

    @Test
    fun computersWithoutAccountsKeepTheirOwnWarnings() {
        val sim = AlertSimulation(A, B)
        sim.report(A, 90.0, id = "openrouter", fetched = 0)
        sim.check(0, sounds = 1, onScreen = 1)
        sim.offline = setOf(A)
        sim.report(B, 90.0, id = "openrouter", reset = WEEK_END + 4000, fetched = 100)
        sim.check(100, sounds = 1, onScreen = 2)
    }

    // Clocks and ends

    @Test
    fun anEntryNoReadingConfirmsEndsAfter31Days() {
        val sim = AlertSimulation(A)
        sim.report(A, 90.0, account = x, reset = null, fetched = 0)
        sim.check(0, sounds = 1, onScreen = 1)
        sim.report(A, null, account = x, fetched = 100, status = "error")
        sim.check(31 * day - 1, sounds = 0, onScreen = 1)
        assertEquals(1, sim.fired.size)
        sim.check(31 * day, sounds = 0, onScreen = 0)
        assertTrue(sim.fired.isEmpty())
        sim.report(A, 90.0, account = x, reset = null, fetched = 31 * day + 1)
        sim.check(31 * day + 1, sounds = 1, onScreen = 1)
    }

    @Test
    fun aComputerWithAWrongClockAlertsOnceAndStillRefills() {
        for (wrong in listOf(3600L, -2 * day, -29 * day, -31 * day, -40 * day, -400 * day)) {
            val sim = AlertSimulation(A)
            for (round in 0L..3L) {
                val time = round * 1000
                sim.report(A, 90.0, account = x, fetched = time + wrong)
                sim.check(time, sounds = if (round == 0L) 1 else 0, onScreen = 1, "$wrong")
            }
            // The clock is right again.
            sim.report(A, 10.0, account = x, fetched = 3100)
            sim.check(3100, sounds = 0, onScreen = 0, "$wrong")
        }
    }

    @Test
    fun aReadingFetchedAtTheSameTimeIsNotNewer() {
        val sim = AlertSimulation(A, B)
        sim.report(A, 90.0, account = x, fetched = 0)
        sim.check(0, sounds = 1, onScreen = 1)
        sim.offline = setOf(A)
        sim.report(B, 60.0, account = x, fetched = 0)
        sim.check(100, sounds = 0, onScreen = 1)
        sim.report(B, 60.0, account = x, fetched = 1)
        sim.check(200, sounds = 0, onScreen = 0)
    }

    @Test
    fun aResetTimeThatArrivesLaterEndsTheEntry() {
        val sim = AlertSimulation(A)
        sim.report(A, 90.0, account = x, reset = null, fetched = 0)
        sim.check(0, sounds = 1, onScreen = 1)
        sim.report(A, 90.0, account = x, reset = 1000, fetched = 100)
        sim.check(100, sounds = 0, onScreen = 1)
        sim.report(A, 90.0, account = x, reset = 1000 + 7 * day, fetched = 1300)
        sim.check(1300, sounds = 1, onScreen = 1, "next cycle")
    }

    @Test
    fun aWarningEndsWithItsOwnCycle() {
        val sim = AlertSimulation(A)
        sim.report(A, 90.0, account = x, reset = 1400, fetched = 0)
        sim.check(0, sounds = 1, onScreen = 1)
        sim.report(A, 90.0, account = x, reset = 1000, fetched = 100)
        sim.check(100, sounds = 1, onScreen = 1)
        sim.check(1299, sounds = 0, onScreen = 1)
        sim.check(1300, sounds = 0, onScreen = 0)
    }

    // Alerts from 2.11.0

    @Test
    fun aWarningFrom2_11_0KeepsWorking() {
        val epoch = START.epochSecond + WEEK_END
        fun old(identity: String, epoch: Long, vararg computers: String) =
            AlertSimulation(*computers).apply {
                fired =
                    listOf(epoch, if (epoch == 0L) 0L else epoch - 200).mapTo(mutableSetOf("damaged")) {
                        AlertSimulation.oldKey(identity, "weekly", it, 80)
                    }
                screen = listOf(AlertSimulation.Warning("meterkat.limit.$identity.weekly", 0, START.epochSecond))
            }
        for (cycle in listOf(epoch, 0L)) {
            val sim = old("claude|$x", cycle, A)
            sim.report(A, null, fetched = 0, status = "error")
            sim.check(0, sounds = 0, onScreen = 1)
            sim.report(A, 90.0, x, fetched = 1)
            sim.check(1, sounds = 0, onScreen = 1)
            sim.report(A, 10.0, x, fetched = 2)
            sim.check(2, sounds = 0, onScreen = 0)
        }
        old("claude|$x", START.epochSecond - 300, A).check(0, sounds = 0, onScreen = 0)
        // It dropped the key when the cycle ended but left the warning.
        old("claude|$x", epoch, A).apply { fired = emptySet() }.check(0, sounds = 0, onScreen = 0)

        val unknown = old("openrouter|unknown@$A", epoch, A, B)
        unknown.offline = setOf(A)
        unknown.report(A, 90.0, id = "openrouter", fetched = 0)
        unknown.report(B, 10.0, id = "openrouter", fetched = 1)
        unknown.check(1, sounds = 0, onScreen = 1)
        unknown.offline = emptySet()
        unknown.report(A, 90.0, id = "openrouter", fetched = 2)
        unknown.check(2, sounds = 0, onScreen = 1)
        unknown.report(A, 10.0, id = "openrouter", fetched = 3)
        unknown.check(3, sounds = 0, onScreen = 0)

        val removed = old("openrouter|unknown@$A", epoch, A, B)
        removed.report(B, 90.0, id = "openrouter", fetched = 0)
        removed.check(0, sounds = 1, onScreen = 2, "another computer")
        removed.clients = removed.clients.drop(1)
        removed.check(1, sounds = 0, onScreen = 1, "computer removed")
    }

    @Test
    fun anExtremeResetDateNeitherCrashesNorStaysForever() {
        val sim = AlertSimulation(A)
        sim.report(A, 90.0, x, reset = 31_000_000_000_000_000L, fetched = 0)
        sim.check(0, sounds = 1, onScreen = 1)
        sim.check(31 * day - 1, sounds = 0, onScreen = 1)
        sim.snapshot(A, null)
        sim.check(31 * day, sounds = 0, onScreen = 0)
    }

    // Reset reminders

    @Test
    fun aScheduledReminderSurvivesAFailedReading() {
        val sim = AlertSimulation(A, B)
        sim.report(A, null, fetched = 0, status = "error")
        val cycle = START.epochSecond + 1000
        fun keeps(window: String = "five_hour", at: Long = 0) =
            AlertRules.keepsResetAlarm("claude|$x", window, cycle, sim.state, START.plusSeconds(at))
        fun restores() = AlertRules.restoresResetAlarm("claude|$x", cycle, sim.state, START)
        assertTrue(keeps())
        assertTrue(restores())
        sim.report(B, 10.0, y, fetched = 0)
        assertTrue("hidden by another account", keeps())
        assertTrue(restores())
        assertFalse("window not announced", keeps("weekly"))
        assertFalse("account gone", keeps(at = 1000 + day))
        sim.report(A, 0.0, x, fetched = 1)
        assertFalse("read again", restores())
        sim.settings = sim.settings.copy(enabled = false)
        assertFalse(keeps())
    }

    // Random sequences

    @Test
    fun randomSequencesOfReadings() {
        for (seed in 0L until 3000L) assertNull("seed $seed", AlertFuzz(seed).run())
    }
}

/**
 * Two computers with their own usage, or on one shared login, reporting for 60 refreshes. Readings
 * go missing, lose their account or reset time, drift, or come from the companion's cache.
 */
private class AlertFuzz(private val seed: Long) {
    private data class Reading(
        val computer: String,
        val account: String?,
        val percent: Double,
        val reset: Long?,
        val fetched: Long,
        val cycle: Long,
    )

    private val random = Random(seed)

    private fun chance(percent: Int) = random.nextInt(100) < percent

    private fun number(range: IntRange) = range.first + random.nextInt(range.last - range.first + 1)

    fun run(): String? {
        val length = 5 * 3600L
        val computers = listOf(A, B)
        // Two logins without or with accounts, then one login that both or one computer names.
        val world = (seed % 4).toInt()
        val x = "x@example.com"
        val accounts =
            listOf(listOf(null, null), listOf(x, "y@example.com"), listOf(x, x), listOf(null, x))[world]
        val isShared = world >= 2
        // Two computers without accounts count as two logins, so only one may lose a shared account.
        val losesReset = !isShared || (world == 2 && seed % 8 < 4)
        val mayLoseAccount = !isShared || (world == 2 && seed % 8 >= 4)
        val sim = AlertSimulation(A, B)
        val usage = intArrayOf(number(0..90), number(0..90))
        var cycle = 0L
        var time = 0L
        val last = arrayOfNulls<Reading>(2)
        val readings = mutableListOf<Reading>()
        /** Alerts since the last clear drop, by cycle and by computer, known account or shared login. */
        val sounded = mutableSetOf<Pair<Long, String>>()

        for (step in 0 until 60) {
            time += number(60..2400)
            if (time / length != cycle) {
                cycle = time / length
                usage.fill(0)
            }
            for (index in 0..1) {
                usage[index] = if (chance(8)) number(0..100) else minOf(usage[index] + number(0..15), 100)
            }
            if (isShared) usage[1] = usage[0]

            sim.offline = emptySet()
            for (index in 0..1) {
                val computer = computers[index]
                if (chance(20)) {
                    sim.offline += computer
                    continue
                }
                if (chance(10)) {
                    sim.report(computer, null, accounts[index].takeIf { chance(50) }, fetched = time, status = "error")
                    continue
                }
                var reading =
                    Reading(
                        computer,
                        accounts[index],
                        usage[index].toDouble(),
                        (cycle + 1) * length + number(-140..140),
                        time,
                        cycle,
                    )
                // Without both, nothing tells that a shared login is the same one, so it may alert twice.
                val losesAccount = mayLoseAccount && (!isShared || index == 0)
                if (losesReset && chance(10)) reading = reading.copy(reset = null)
                else if (losesAccount && chance(10)) reading = reading.copy(account = null)
                // A cached reading without a reset time can't be told from a new one once its cycle is over.
                val cached = last[index]
                if (cached != null && chance(15) && (cached.reset != null || cached.cycle == cycle)) reading = cached
                last[index] = reading
                sim.report(computer, reading.percent, reading.account, reset = reading.reset, fetched = reading.fetched)
                readings += reading
                if (reading.percent <= 75) {
                    if (isShared) sounded.clear()
                    sounded.removeAll { it.second == computer || it.second == reading.account }
                }
            }

            val before = sim.screen
            val due = sim.refresh(time)
            val now = START.plusSeconds(time).epochSecond
            for (alert in due) {
                val source = readings.last { it.computer == alert.provider.sourceClientId }
                val keys = listOfNotNull(source.computer, source.account, "shared".takeIf { isShared }).map { source.cycle to it }
                if (keys.any { it in sounded }) return "step $step: alerted twice"
                sounded += keys
            }
            for (warning in sim.screen) {
                val limit = if (warning.cycle != 0L) warning.cycle + 300 else warning.postedAt + 31 * 86_400
                if (limit <= now) return "step $step: outlived its cycle"
            }
            for (warning in before.filter { old -> sim.screen.none { it.tag == old.tag } }) {
                val own =
                    readings
                        .filter {
                            warning.tag == "meterkat.limit.claude|${it.account ?: "unknown@${it.computer}"}.weekly" ||
                                warning.tag == "meterkat.limit.claude|unknown@${it.computer}.weekly"
                        }
                        .maxByOrNull { it.fetched } ?: continue
                if (own.cycle != cycle || own.percent < 80) continue
                if (warning.postedAt < START.epochSecond + cycle * length) continue
                return "step $step: cleared at ${own.percent}%"
            }
        }
        return null
    }
}
