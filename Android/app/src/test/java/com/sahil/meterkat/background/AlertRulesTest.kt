package com.sahil.meterkat.background

import com.sahil.meterkat.background.AlertRules.Verdict
import com.sahil.meterkat.model.ClientRecord
import com.sahil.meterkat.model.MeterkatState
import com.sahil.meterkat.model.ProviderPreferences
import com.sahil.meterkat.model.ProviderUsage
import com.sahil.meterkat.model.UsagePreferences
import com.sahil.meterkat.model.UsageWindow
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AlertRulesTest {
    private val now = Instant.parse("2026-10-24T21:50:51Z")
    private val reset = now.plusSeconds(3 * 86_400)
    private val me = "claude|me@example.co"

    private fun weekly(percent: Double, resetsAt: Instant? = reset) =
        UsageWindow("weekly", "weekly", "Weekly", percent, resetsAt?.toString())

    private fun claude(
        percent: Double,
        account: String? = "me@example.co",
        resetsAt: Instant? = reset,
        status: String = "ok",
        stale: Boolean = false,
    ) =
        ProviderUsage(
            "claude",
            "Claude",
            account = account,
            status = status,
            windows = listOf(weekly(percent, resetsAt)),
            stale = stale,
            sourceClientId = "mac",
        )

    private val failed =
        ProviderUsage("claude", "Claude", status = "error", sourceClientId = "mac")

    private fun state(
        vararg providers: ProviderUsage,
        computers: List<String> = listOf("mac"),
        settings: ProviderPreferences = ProviderPreferences(),
    ) =
        MeterkatState(
            clients = computers.map { ClientRecord(it, it, emptyList()) },
            providers = providers.toList(),
            preferences = UsagePreferences(providers = mapOf("claude" to settings)),
        )

    private fun warning(
        identity: String = me,
        window: String = "weekly",
        cycle: Long = reset.epochSecond,
        computer: String? = "mac",
    ) = AlertRules.LimitWarning(identity, window, cycle, computer)

    /** One refresh, with the rules in the order `Alerts.process` runs them. */
    private fun alerts(fired: MutableSet<String>, state: MeterkatState): Boolean {
        val kept = AlertRules.remainingFired(fired, emptyList(), state, now)
        fired.retainAll(kept)
        val provider = state.providers.single()
        if (!AlertRules.isCurrent(provider)) return false
        val window = provider.windows.single()
        val threshold = state.preferences.providers.getValue("claude").limitThreshold
        val epoch = window.resetsAt?.let { Instant.parse(it).epochSecond } ?: 0L
        val covered =
            fired.any {
                AlertRules.covers(it, provider.identityKey, window.id, epoch, threshold.toInt())
            }
        if (!AlertRules.shouldFireThreshold(window.percent, threshold, covered)) return false
        fired += AlertRules.thresholdKey(provider.identityKey, window.id, epoch, threshold.toInt())
        return true
    }

    @Test
    fun aFailedProviderWithoutAnAccountKeepsTheWarningUntilItsCycleEnds() {
        listOf("error", "not_signed_in").forEach {
            val state = state(failed.copy(status = it))
            assertEquals(Verdict.Keep, AlertRules.verdict(warning(), state, now))
            assertEquals(Verdict.Clear, AlertRules.verdict(warning(), state, reset))
        }
        val unknown = state(claude(90.0, account = null))
        assertEquals(Verdict.Keep, AlertRules.verdict(warning(), unknown, now))
        val staleOther = state(claude(10.0, account = "other@example.com", stale = true))
        assertEquals(Verdict.Keep, AlertRules.verdict(warning(), staleOther, now))
        assertEquals(Verdict.Keep, AlertRules.verdict(warning(), state(claude(0.0, stale = true)), now))
        assertEquals(Verdict.Keep, AlertRules.verdict(warning(), state(claude(0.0, status = "error")), now))
    }

    /** `ClientMerge` gives a failed computer without an account the only account it knows. */
    @Test
    fun aFailedAccountHiddenByAnotherOneKeepsItsWarning() {
        val merged = state(claude(10.0, account = "other@example.com"))
        assertEquals(Verdict.Keep, AlertRules.verdict(warning(), merged, now))
        assertEquals(Verdict.Keep, AlertRules.verdict(warning(computer = null), merged, now))
        assertEquals(Verdict.Keep, AlertRules.verdict(warning(), state(), now))
    }

    @Test
    fun removingTheComputerOrTurningAlertsOffClearsTheWarning() {
        val other = failed.copy(status = "not_signed_in", sourceClientId = "linux")
        val removed = state(other, computers = listOf("linux"))
        assertEquals(Verdict.ClearAndForget, AlertRules.verdict(warning(), removed, now))
        val none = state(computers = emptyList())
        assertEquals(Verdict.ClearAndForget, AlertRules.verdict(warning(computer = null), none, now))
        val elsewhere = state(claude(90.0), computers = listOf("linux"))
        assertEquals(Verdict.Keep, AlertRules.verdict(warning(), elsewhere, now))
        listOf(ProviderPreferences(enabled = false), ProviderPreferences(limitAlerts = false)).forEach {
            assertEquals(Verdict.Clear, AlertRules.verdict(warning(), state(claude(90.0), settings = it), now))
            assertEquals(Verdict.Clear, AlertRules.verdict(warning(), state(failed, settings = it), now))
        }
    }

    @Test
    fun aMissingAccountWithoutAResetTimeGoesOnceTheProviderIsReadAgain() {
        assertEquals(Verdict.Keep, AlertRules.verdict(warning(cycle = 0), state(failed), now))
        val other = state(claude(10.0, account = "other@example.com"))
        assertEquals(Verdict.ClearAndForget, AlertRules.verdict(warning(cycle = 0), other, now))
        val unknown = warning(identity = "claude|unknown@mac")
        assertEquals(Verdict.ClearAndForget, AlertRules.verdict(unknown, state(claude(90.0)), now))
    }

    @Test
    fun aFiveHourResetKeepsTheWeeklyWarningAndAccountsStaySeparate() {
        val session = UsageWindow("five_hour", "session", "5-hour", 2.0, now.plusSeconds(18_000).toString())
        val mine = claude(90.0)
        val reading =
            state(
                mine.copy(windows = mine.windows + session),
                claude(10.0, account = "me@example.co.uk"),
            )
        assertEquals(Verdict.Keep, AlertRules.verdict(warning(), reading, now))
        assertEquals(
            Verdict.Clear,
            AlertRules.verdict(warning(identity = "claude|me@example.co.uk"), reading, now),
        )
        assertEquals(
            Verdict.Clear,
            AlertRules.verdict(warning(window = "five_hour", cycle = now.epochSecond), reading, now),
        )
        assertEquals(Verdict.Keep, AlertRules.verdict(warning(window = "gone"), reading, now))
        val moved = state(claude(90.0, resetsAt = reset.plusSeconds(301)))
        assertEquals(Verdict.Clear, AlertRules.verdict(warning(), moved, now))
    }

    @Test
    fun aRefillClearsTheWarningAndAlertsAgainButASmallDipDoesNot() {
        listOf(reset, null).forEach { cycle ->
            val posted = warning(cycle = cycle?.epochSecond ?: 0)
            val fired = mutableSetOf<String>()
            assertTrue(alerts(fired, state(claude(80.0, resetsAt = cycle))))
            val dip = state(claude(75.1, resetsAt = cycle))
            assertEquals(Verdict.Keep, AlertRules.verdict(posted, dip, now))
            assertFalse(alerts(fired, dip))
            assertFalse(alerts(fired, state(claude(81.0, resetsAt = cycle))))
            val refill = state(claude(75.0, resetsAt = cycle))
            assertEquals(Verdict.Clear, AlertRules.verdict(posted, refill, now))
            assertFalse(alerts(fired, refill))
            assertTrue(alerts(fired, state(claude(81.0, resetsAt = cycle))))
        }
    }

    @Test
    fun onlyATrustworthyRefillOfTheSameAccountForgetsTheAlert() {
        val fired = mutableSetOf<String>()
        assertTrue(alerts(fired, state(claude(90.0))))
        assertFalse(alerts(fired, state(claude(0.0, stale = true))))
        assertFalse(alerts(fired, state(claude(0.0, status = "error"))))
        assertFalse(alerts(fired, state(claude(0.0, account = "me@example.co.uk"))))
        assertFalse(alerts(fired, state(claude(90.0))))
    }

    @Test
    fun loweringTheThresholdNeverAlertsOnFallingUsage() {
        val fired = mutableSetOf<String>()
        val high = ProviderPreferences(limitThreshold = 95.0)
        assertTrue(alerts(fired, state(claude(96.0), settings = high)))
        assertFalse(alerts(fired, state(claude(88.0))))
    }

    @Test
    fun forgettingAWarningAndEndedCyclesLeaveOtherKeysAlone() {
        val mine = AlertRules.thresholdKey(me, "weekly", reset.epochSecond, 80)
        val session = AlertRules.thresholdKey(me, "five_hour", reset.epochSecond, 80)
        val other = AlertRules.thresholdKey("$me.uk", "weekly", 0, 80)
        val ended = AlertRules.thresholdKey("$me.uk", "weekly", now.epochSecond, 80)
        assertEquals(
            setOf(session, other),
            AlertRules.remainingFired(setOf(mine, session, other, ended), listOf(warning()), state(), now),
        )
    }

    @Test
    fun anOldWarningTakesItsExactAccountAndCycleFromTheHistory() {
        val fired =
            setOf(
                AlertRules.thresholdKey("$me.uk", "weekly", reset.epochSecond, 80),
                AlertRules.thresholdKey(me, "weekly", reset.epochSecond + 60, 80),
                "damaged",
            )
        assertEquals(
            warning(identity = "$me.uk", computer = null),
            AlertRules.oldWarning("meterkat.limit.$me.uk.weekly", fired),
        )
        assertEquals(
            warning(cycle = reset.epochSecond + 60, computer = null),
            AlertRules.oldWarning("meterkat.limit.$me.weekly", fired),
        )
        assertNull(AlertRules.oldWarning("meterkat.limit.$me.five_hour", fired))
    }

    @Test
    fun theNewestResetReminderOfEachAccountStaysAcrossBothTagFormats() {
        val history = setOf(AlertRules.resetDeliveryPreferenceKey(me, "five_hour"), "fired_thresholds")
        val state = state(claude(1.0, account = "me@example.co.uk"))
        val posted =
            listOf(
                "meterkat.reset.notification.$me.five_hour" to 1L,
                AlertRules.resetNotificationTag(me) to 2L,
                "meterkat.reset.notification.$me.uk.weekly" to 9L,
                AlertRules.resetNotificationTag("$me.uk") to 8L,
            )
        val reminders = posted.map { (tag, time) ->
            AlertRules.ResetReminder(tag, AlertRules.resetIdentity(tag, history, state)!!, time)
        }
        assertEquals(listOf(me, me, "$me.uk", "$me.uk"), reminders.map { it.identity })
        assertEquals(
            setOf(posted[0].first, posted[3].first),
            AlertRules.supersededReminders(reminders).toSet(),
        )
        assertNull(AlertRules.resetIdentity("meterkat.reset.notification.$me.other", history, state))
        assertNull(AlertRules.resetIdentity("meterkat.reset.account.%%", history, state))
        assertNull(AlertRules.resetIdentity("meterkat.limit.$me.weekly", history, state))
    }

    @Test
    fun anExtremeResetDateNeitherThrowsNorOverflows() {
        assertNull(AlertRules.timeoutMillis(now, Instant.MAX))
        assertNull(AlertRules.timeoutMillis(now, Instant.MIN))
        assertNull(AlertRules.timeoutMillis(now, now))
        assertEquals(1L, AlertRules.timeoutMillis(now, now.plusNanos(1)))
        assertEquals(3 * 86_400_000L, AlertRules.timeoutMillis(now, reset))
        assertEquals(reset.toEpochMilli(), AlertRules.alarmMillis(reset.epochSecond))
        assertTrue(AlertRules.alarmMillis(Instant.MAX.epochSecond) > reset.toEpochMilli())
        val extreme = state(claude(90.0, resetsAt = Instant.MAX))
        assertEquals(Verdict.Clear, AlertRules.verdict(warning(), extreme, now))
        assertTrue(alerts(mutableSetOf(), extreme))
    }

    @Test
    fun resetTagsKeepAccountsSeparate() {
        assertNotEquals(AlertRules.resetNotificationTag("claude|one"), AlertRules.resetNotificationTag("claude|two"))
        assertNotEquals(AlertRules.resetNotificationTag("claude|one"), AlertRules.resetNotificationTag("openai|one"))
    }

    @Test
    fun thresholdKeyRoundTripsIdentitiesContainingSeparators() {
        val identity = "openai|user.name@example.com|work"
        val key = AlertRules.thresholdKey(identity, "five_hour.window", 1_800_000_000L, 80)

        assertTrue(AlertRules.covers(key, identity, "five_hour.window", 1_800_000_250L, 80))
        assertFalse(
            AlertRules.covers(key, "openai|different", "five_hour.window", 1_800_000_250L, 80)
        )
        assertFalse(AlertRules.covers(key, identity, "weekly", 1_800_000_250L, 80))
    }

    @Test
    fun higherThresholdAndFiveMinuteCycleJitterAreDeduplicated() {
        val existing = AlertRules.thresholdKey("claude|personal", "weekly", 900_000L, 90)

        assertTrue(AlertRules.covers(existing, "claude|personal", "weekly", 900_300L, 80))
        assertFalse(AlertRules.covers(existing, "claude|personal", "weekly", 900_301L, 80))
        assertFalse(AlertRules.covers(existing, "claude|personal", "weekly", 900_000L, 91))
    }

    @Test
    fun belowThresholdDoesNotCreateADeliveryRecord() {
        assertFalse(AlertRules.shouldFireThreshold(79.9, 80.0, alreadyCovered = false))
        assertTrue(AlertRules.shouldFireThreshold(80.0, 80.0, alreadyCovered = false))
        assertFalse(AlertRules.shouldFireThreshold(95.0, 80.0, alreadyCovered = true))
    }

    @Test
    fun staleRemindersRemainOnlyWhileProviderAndWindowAreEnabled() {
        assertTrue(
            AlertRules.keepResetAlarm(
                providerPresent = true,
                providerEnabled = true,
                windowEnabled = true,
            )
        )
        assertFalse(
            AlertRules.keepResetAlarm(
                providerPresent = true,
                providerEnabled = false,
                windowEnabled = true,
            )
        )
        assertFalse(
            AlertRules.keepResetAlarm(
                providerPresent = true,
                providerEnabled = true,
                windowEnabled = false,
            )
        )
        assertFalse(
            AlertRules.keepResetAlarm(
                providerPresent = false,
                providerEnabled = true,
                windowEnabled = true,
            )
        )
    }

    @Test
    fun resetDeliveryIsDeduplicatedForTheSameCycleWithClockJitter() {
        assertTrue(AlertRules.resetWasFired(1_800_000_000L, 1_800_000_300L))
        assertFalse(AlertRules.resetWasFired(1_800_000_000L, 1_800_000_301L))
        assertFalse(AlertRules.resetWasFired(0L, 1_800_000_000L))
        assertTrue(
            AlertRules.resetDeliveryPreferenceKey("openai|user@home", "five_hour") !=
                AlertRules.resetDeliveryPreferenceKey("openai|user@work", "five_hour")
        )
    }
}
