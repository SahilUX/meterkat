package com.sahil.meterkat

import com.sahil.meterkat.model.*
import org.junit.Assert.*
import org.junit.Test

/** Decodes the golden `/v1/usage` file the companion writes (tests/fixtures/v1-usage.json). */
class V1FixtureTest {
    private val snapshot: UsageSnapshot by lazy {
        val text = javaClass.getResource("/v1-usage.json")!!.readText()
        usageJson.decodeFromString<UsageSnapshot>(text)
    }

    @Test
    fun decodesTheEnvelope() {
        assertEquals("2.5.17", snapshot.companionVersion)
        assertEquals("testbox", snapshot.host)
        assertNotNull(instant(snapshot.generatedAt))
        assertEquals(listOf("claude", "openai", "openrouter", "cursor", "copilot", "zai"), snapshot.providers.map { it.id })
    }

    @Test
    fun decodesWindowKindsAndPercents() {
        val claude = snapshot.providers.single { it.id == "claude" }
        assertEquals(listOf("session", "weekly", "model"), claude.windows.map { it.kind })
        assertEquals("Max", claude.planName)
        assertEquals(38.5, claude.windows.single { it.id == "weekly" }.percent, 0.0)
        assertEquals("Current session", claude.windows.first().title)
        assertEquals(setOf("monthly"), snapshot.providers.single { it.id == "cursor" }.windows.map { it.kind }.toSet())
        val credit = snapshot.providers.single { it.id == "openrouter" }.windows.single()
        assertEquals("credit", credit.kind)
        assertNull(credit.resetsAt)
        assertNull(credit.windowSeconds)
        assertTrue(snapshot.providers.flatMap { it.windows }.all { it.percent.isFinite() })
    }

    @Test
    fun decodesDetailsBreakdownAndStatuses() {
        val claude = snapshot.providers.single { it.id == "claude" }
        assertEquals("Extra usage", claude.details.single().label)
        assertEquals(listOf("claude_code", "chat"), claude.breakdown!!.rows.map { it.key })
        assertEquals("not_signed_in", snapshot.providers.single { it.id == "copilot" }.status)
        val failed = snapshot.providers.single { it.id == "zai" }
        assertEquals("error", failed.status)
        assertNotNull(failed.error)
        assertTrue(failed.windows.isEmpty())
    }

    @Test
    fun decodesApiCostPeriods() {
        val cost = snapshot.providers.single { it.id == "claude" }.apiCost!!
        assertEquals(setOf("day", "week", "month", "all"), cost.periods!!.keys)
        assertTrue(cost.periods!!.getValue("week").models!!.isNotEmpty())
        assertNotNull(snapshot.providers.single { it.id == "openai" }.apiCost?.periods?.get("week"))
    }
}
