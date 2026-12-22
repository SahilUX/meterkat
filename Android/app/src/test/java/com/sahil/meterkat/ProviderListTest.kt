package com.sahil.meterkat

import com.sahil.meterkat.domain.ProviderList
import com.sahil.meterkat.model.ProviderPreferences
import com.sahil.meterkat.model.ProviderSort
import com.sahil.meterkat.model.ProviderUsage
import com.sahil.meterkat.model.UsagePreferences
import com.sahil.meterkat.model.UsageWindow
import com.sahil.meterkat.model.providerNames
import com.sahil.meterkat.model.usageJson
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class ProviderListTest {
    private val now = Instant.parse("2026-12-23T00:00:00Z")

    private fun usage(id: String, percent: Double, hours: Long) =
        ProviderUsage(id, id, status = "ok", windows = listOf(UsageWindow("five_hour", "session", "5-hour", percent, "${now.plusSeconds(hours * 3600)}")))

    private val reported = listOf(
        usage("claude", 80.0, 3),
        usage("openai", 20.0, 1),
        usage("copilot", 50.0, 2),
        ProviderUsage("gemini", "Gemini", status = "not_signed_in"),
    )

    private fun order(prefs: UsagePreferences) = ProviderList.added(prefs, reported, now)

    @Test
    fun anUpdateKeepsTheProvidersShown() {
        assertEquals(emptyList<String>(), ProviderList.added(UsagePreferences(), emptyList(), now))
        assertEquals(listOf("claude", "openai", "copilot", "gemini"), order(UsagePreferences()))
        assertEquals(UsagePreferences(remaining = true), usageJson.decodeFromString<UsagePreferences>("""{"remaining":true}"""))
    }

    @Test
    fun anUpdateKeepsSavedSwitches() {
        fun saved(vararg on: Pair<String, Boolean>) =
            UsagePreferences(providers = on.associate { (id, enabled) -> id to ProviderPreferences(enabled = enabled) })
        assertEquals(listOf("openai", "gemini"), order(saved("claude" to false, "openai" to true, "copilot" to false)))
        assertEquals("On, though no computer reports it", listOf("claude", "openai", "copilot", "gemini", "cursor").toSet(), order(saved("cursor" to true)).toSet())
        assertEquals(emptyList<String>(), order(saved("claude" to false, "openai" to false, "copilot" to false, "gemini" to false)))
        assertEquals("An id from a newer build", order(UsagePreferences()), order(saved("newprovider" to true)))
    }

    @Test
    fun turningOneOffLeavesTheOthersAndKeepsItsAlerts() {
        val prefs = UsagePreferences(providers = mapOf("claude" to ProviderPreferences(limitThreshold = 60.0)))
        val off = ProviderList.set("claude", false, prefs)
        assertEquals(listOf("openai", "copilot", "gemini"), order(off))
        assertEquals("claude", ProviderList.toAdd(off, reported).first())
        assertFalse("openai" in ProviderList.toAdd(off, reported))

        val back = ProviderList.set("claude", true, ProviderList.reorder(listOf("gemini", "copilot", "openai"), off))
        assertEquals(listOf("gemini", "copilot", "openai", "claude"), order(back))
        assertEquals(60.0, back.providers.getValue("claude").limitThreshold, 0.0)
    }

    @Test
    fun sorts() {
        fun by(key: String, descending: Boolean = false) = order(UsagePreferences(providerSort = ProviderSort(key, descending)))
        assertEquals(listOf("claude", "copilot", "openai", "gemini"), by(ProviderSort.USAGE_LEFT))
        assertEquals(listOf("openai", "copilot", "claude", "gemini"), by(ProviderSort.USAGE_LEFT, true))
        assertEquals(listOf("openai", "copilot", "claude", "gemini"), by(ProviderSort.NEXT_RESET))
        assertEquals(listOf("claude", "copilot", "openai", "gemini"), by(ProviderSort.NEXT_RESET, true))
        assertEquals(by(ProviderSort.NAME).reversed(), by(ProviderSort.NAME, true))
        assertEquals(by(ProviderSort.NAME).sortedBy { providerNames.getValue(it).lowercase() }, by(ProviderSort.NAME))
        assertEquals("A sort from a newer build", order(UsagePreferences()), by("fromTheFuture"))
        assertEquals(ProviderSort(), ProviderList.reorder(listOf("copilot"), UsagePreferences(providerSort = ProviderSort(ProviderSort.NAME))).providerSort)
    }

    @Test
    fun theUsagePageFollowsTheSameOrder() {
        val prefs = ProviderList.reorder(listOf("copilot", "claude"), UsagePreferences())
        val unknown = usage("newprovider", 10.0, 1)
        assertEquals(
            listOf("copilot", "claude", "openai", "gemini", "newprovider"),
            ProviderList.sorted(listOf(unknown) + reported, prefs, now).map { it.id },
        )
    }

    @Test
    fun theAddListSaysWhatIsMissing() {
        assertEquals("Needs a sign-in on your computer", ProviderList.hint("gemini", reported))
        assertEquals("Needs an API key on your computer", ProviderList.hint("deepseek", emptyList()))
        assertEquals("Not reported by your computer. Check it's turned on there.", ProviderList.hint("deepseek", reported))
        assertEquals("Signed in", ProviderList.hint("claude", reported))
    }
}
