package com.sahil.meterkat

import com.sahil.meterkat.domain.AlertSummary
import com.sahil.meterkat.model.ProviderPreferences
import com.sahil.meterkat.model.UsagePreferences
import com.sahil.meterkat.model.providerNames
import org.junit.Assert.assertEquals
import org.junit.Test

class AlertSummaryTest {
    private val off = ProviderPreferences(enabled = false)
    private val quiet = ProviderPreferences(limitAlerts = false, resetWindows = emptySet())

    private fun only(vararg on: Pair<String, ProviderPreferences>) =
        UsagePreferences(providers = providerNames.keys.associateWith { off } + on)

    @Test
    fun providersNamesTheAddedOnes() {
        assertEquals("None added", AlertSummary.providers(UsagePreferences(), emptyList()))
        assertEquals("Claude and ChatGPT", AlertSummary.providers(only("claude" to quiet, "openai" to quiet), emptyList()))
        assertEquals("Claude, ChatGPT and 1 more", AlertSummary.providers(only("claude" to quiet, "openai" to quiet, "copilot" to quiet), emptyList()))
    }

    @Test
    fun theRootRowNamesWarningsThenRemindersThenNothing() {
        assertEquals(
            "Limit warnings on for 1 provider",
            AlertSummary.alerts(only("claude" to ProviderPreferences(), "openai" to quiet), emptyList()),
        )
        assertEquals(
            "Limit warnings on for 2 providers",
            AlertSummary.alerts(only("claude" to ProviderPreferences(), "openai" to ProviderPreferences()), emptyList()),
        )
        assertEquals(
            "Reset reminders on for 1 provider",
            AlertSummary.alerts(only("claude" to quiet.copy(resetWindows = setOf("weekly"))), emptyList()),
        )
        assertEquals("No alerts on", AlertSummary.alerts(only("claude" to quiet), emptyList()))
        // A provider that is off sends nothing, whatever its saved alerts say.
        assertEquals("No alerts on", AlertSummary.alerts(only(), emptyList()))
    }

    @Test
    fun aProviderSummaryHonoursRemaining() {
        val prefs = only("claude" to ProviderPreferences(limitThreshold = 80.0, resetWindows = setOf("five_hour", "weekly")))
        assertEquals("Warn at 80% used · 2 reset reminders", AlertSummary.provider("claude", prefs, emptyList()))
        assertEquals(
            "Warn at 20% left · 2 reset reminders",
            AlertSummary.provider("claude", prefs.copy(remaining = true), emptyList()),
        )
    }

    @Test
    fun aProviderSummaryCountsOnlyItsOwnLimits() {
        // "monthly" is not a Claude limit, so it is not counted as a reminder.
        val prefs = only("claude" to ProviderPreferences(limitAlerts = false, resetWindows = setOf("weekly", "monthly")))
        assertEquals("1 reset reminder", AlertSummary.provider("claude", prefs, emptyList()))
        assertEquals("No alerts", AlertSummary.provider("claude", only("claude" to quiet), emptyList()))
    }
}
