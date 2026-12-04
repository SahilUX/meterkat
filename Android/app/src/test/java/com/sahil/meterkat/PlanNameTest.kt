package com.sahil.meterkat

import com.sahil.meterkat.model.ProviderUsage
import com.sahil.meterkat.model.UsageSnapshot
import com.sahil.meterkat.model.usageJson
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** `planName` (companion 2.5.18+) and plans without a 5-hour window. Fake values only. */
class PlanNameTest {
    private fun provider(fields: String): ProviderUsage =
        usageJson.decodeFromString<UsageSnapshot>(
            """{"generatedAt":"2026-12-01T00:00:00Z","providers":[{"id":"claude","name":"Claude",$fields"status":"ok"}]}"""
        ).providers.single()

    @Test fun planNameIsDecodedNextToPlan() {
        val claude = provider(""""plan":"max","planName":"Ultra",""")
        assertEquals("max", claude.plan)
        assertEquals("Ultra", claude.planName)
        assertEquals("Ultra", claude.planLabel)
    }

    @Test fun olderCompanionKeepsTheOldLabel() {
        assertNull(provider(""""plan":"max",""").planName)
        assertEquals("Max", provider(""""plan":"max",""").planLabel)
        assertEquals("Pro+", provider(""""plan":"pro+",""").planLabel)
    }

    @Test fun planNameIsShownAsWritten() {
        assertEquals("Pro Max", provider(""""plan":"promax","planName":"Pro Max",""").planLabel)
        assertEquals("Max", provider(""""plan":"max","planName":" ",""").planLabel)
        assertNull(provider(""""plan":"",""").planLabel)
        assertNull(provider("").planLabel)
    }

    @Test fun claudeFiveHourWidgetShowsTheWeeklyOnAPlanWithoutASession() {
        val windows =
            """"windows":[{"id":"weekly_fable","kind":"model","label":"Fable","percent":80,"windowSeconds":604800},""" +
                """{"id":"weekly","kind":"weekly","label":"Weekly","percent":40,"windowSeconds":604800}],"""
        val ultra = provider(windows)
        assertEquals("weekly", ultra.widgetWindow("five_hour")?.id)
        assertEquals("weekly_fable", ultra.widgetWindow("weekly_fable")?.id)
        assertNull(ultra.widgetWindow("monthly"))
        val max = provider(
            """"windows":[{"id":"five_hour","kind":"session","label":"5-hour","percent":5,"windowSeconds":18000},""" +
                """{"id":"weekly","kind":"weekly","label":"Weekly","percent":40,"windowSeconds":604800}],""",
        )
        assertEquals("five_hour", max.widgetWindow("five_hour")?.id)
        // Other providers don't fall back.
        val zai = usageJson.decodeFromString<UsageSnapshot>(
            """{"generatedAt":"2026-12-01T00:00:00Z","providers":[{"id":"zai","name":"Z.ai","status":"ok",""" +
                """"windows":[{"id":"weekly","kind":"weekly","label":"Weekly","percent":1}]}]}"""
        ).providers.single()
        assertNull(zai.widgetWindow("five_hour"))
    }

    @Test fun weeklyOnlyPlanDecodesWithoutASessionWindow() {
        val ultra = provider(
            """"plan":"max","planName":"Ultra","windows":[""" +
                """{"id":"weekly","kind":"weekly","label":"Weekly","percent":40,"windowSeconds":604800},""" +
                """{"id":"weekly_fable","kind":"model","label":"Fable","percent":9,"windowSeconds":604800}],""",
        )
        assertEquals(listOf("weekly", "weekly_fable"), ultra.windows.map { it.id })
    }
}
