package com.sahil.meterkat.background

import android.content.ContextWrapper
import com.sahil.meterkat.model.MeterkatState
import com.sahil.meterkat.model.ProviderUsage
import com.sahil.meterkat.model.UsageWindow
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/** Keys, tags and times. `AlertScenarioTest` covers when alerts sound and warnings go. */
class AlertRulesTest {
    private val now = Instant.parse("2026-10-24T21:50:51Z")
    private val me = "claude|me@example.co"

    @Test
    fun nothingIsTouchedBeforeTheSavedComputersAreRead() {
        val context =
            object : ContextWrapper(null) {
                override fun getSystemService(name: String): Any = throw AssertionError("used $name")

                override fun getSharedPreferences(name: String, mode: Int) = throw AssertionError("used $name")

                override fun getSystemServiceName(type: Class<*>): String = throw AssertionError("used $type")
            }
        Alerts.process(context, MeterkatState(loaded = false))
        Alerts.reschedule(context, MeterkatState(loaded = false))
        val touched = runCatching { Alerts.process(context, MeterkatState(loaded = true)) }.isFailure
        if (!touched) fail("The last computer was removed, so the alerts must be cleared.")
    }

    @Test
    fun keysRoundTripAndOldKeysStillRead() {
        val limit = AlertRules.FiredLimit("openai|user.name@example.com|work", "five_hour.window", 1_800_000_000L, 80, "mac.1", 5L)
        assertEquals(limit, AlertRules.parse(limit.key))
        val old = limit.copy(computer = null, asOf = null)
        assertEquals(old, AlertRules.parse(old.key))
        assertEquals(old, AlertRules.parse(AlertSimulation.oldKey(old.identity, old.window, old.epoch, old.threshold)))
        val unknown = AlertRules.parse(AlertSimulation.oldKey("kimi|unknown@mac", "weekly", 0, 80))!!
        assertEquals("mac", unknown.computer)
        assertTrue(unknown.hasUnknownAccount)
        val account = AlertRules.parse(AlertSimulation.oldKey("kimi|unknown@example.com", "weekly", 0, 80))!!
        assertFalse(account.hasUnknownAccount)
        assertNull(AlertRules.parse("damaged"))
        assertNull(AlertRules.parse("v1.%.%.1.80"))
    }

    @Test
    fun aWarningIsMatchedByItsWholeTag() {
        val state = MeterkatState()
        val other = setOf(AlertRules.FiredLimit("$me.uk", "weekly", 0, 80))
        val posted = now.epochSecond
        assertTrue(AlertRules.keeps("meterkat.limit.$me.uk.weekly", 0, posted, other, state, now))
        assertFalse(AlertRules.keeps("meterkat.limit.$me.weekly", 0, posted, other, state, now))
    }

    @Test
    fun anExtremeResetDateDoesNotOverflow() {
        val month = AlertRules.MAXIMUM_AGE * 1000
        assertEquals(month, AlertRules.timeoutMillis(now, Instant.MAX.epochSecond))
        assertEquals(1000L, AlertRules.timeoutMillis(now, Instant.MIN.epochSecond))
        assertEquals(month, AlertRules.timeoutMillis(now, 0))
        assertEquals(400_000L, AlertRules.timeoutMillis(now, now.epochSecond + 100))
        assertEquals(now.epochSecond * 1000, AlertRules.alarmMillis(now.epochSecond))
        assertTrue(AlertRules.alarmMillis(Instant.MAX.epochSecond) > now.toEpochMilli())
    }

    @Test
    fun theNewestResetReminderOfEachAccountStaysAcrossBothTagFormats() {
        val history = setOf(AlertRules.resetDeliveryPreferenceKey(me, "five_hour"), "fired_thresholds")
        val windows = listOf(UsageWindow("weekly", label = "Weekly", percent = 1.0))
        val usage = ProviderUsage("claude", "Claude", account = "me@example.co.uk", status = "ok", windows = windows)
        val state = MeterkatState(providers = listOf(usage))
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
    fun resetTagsKeepAccountsSeparate() {
        assertNotEquals(AlertRules.resetNotificationTag("claude|one"), AlertRules.resetNotificationTag("claude|two"))
        assertNotEquals(AlertRules.resetNotificationTag("claude|one"), AlertRules.resetNotificationTag("openai|one"))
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
