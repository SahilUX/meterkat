package com.sahil.meterkat

import com.sahil.meterkat.domain.About
import com.sahil.meterkat.domain.AboutEntry
import com.sahil.meterkat.domain.ChartScale
import com.sahil.meterkat.domain.ChartSummary
import org.junit.Assert.*
import org.junit.Test

class ChartSummaryTest {
    private val day = 86_400L

    @Test
    fun spokenSummaryMatchesTheSpec() {
        assertEquals(
            "Claude, weekly limit, 68 percent used, resets in 3 days, updated 10 minutes ago",
            ChartSummary.spoken("Claude", "Weekly limit", 68.0, false, 3 * day + 5_000, 600),
        )
    }

    @Test
    fun remainingModeSaysRemaining() {
        assertEquals(
            "Codex, current session, 32 percent remaining, resets in 2 hours, updated just now",
            ChartSummary.spoken("Codex", "Current session", 32.0, true, 2 * 3_600 + 90, 20),
        )
    }

    @Test
    fun missingPartsAreLeftOut() {
        assertEquals("weekly limit, 5 percent used", ChartSummary.spoken(null, "Weekly limit", 5.4, false, null, null))
    }

    @Test
    fun aPassedResetAndAMissingHistoryAreSaid() {
        assertEquals(
            "Claude, weekly limit, 0 percent used, this window has reset",
            ChartSummary.spoken("Claude", "Weekly limit", 0.0, false, -5, null),
        )
        assertTrue(ChartSummary.spoken("Claude", "Weekly limit", 10.0, false, 100, null, hasHistory = false).endsWith("not enough history yet"))
    }

    @Test
    fun durationsUseTheLargestSensibleUnit() {
        assertEquals("1 minute", ChartSummary.duration(5))
        assertEquals("10 minutes", ChartSummary.duration(600))
        assertEquals("1 hour", ChartSummary.duration(3_600))
        assertEquals("36 hours", ChartSummary.duration(36 * 3_600L))
        assertEquals("2 days", ChartSummary.duration(2 * day))
    }

    @Test
    fun theScaleNeverShrinksBelowTheLimitAndGrowsPastIt() {
        assertEquals(100.0, ChartScale.max(40.0), 0.0)
        assertEquals(130.0, ChartScale.max(130.0), 0.0)
        assertEquals(900.0, ChartScale.max(900.0), 0.0)
        assertEquals(112.0, ChartScale.max(112.0), 0.0)
        assertEquals(100.0, ChartScale.max(Double.NaN), 0.0)
    }

    @Test
    fun legendIsTheSpecText() {
        assertEquals("Solid: so far · Dashed: forecast · Dotted: even pace", ChartSummary.LEGEND)
    }

    @Test
    fun aboutRowsFollowTheSpecOrderWithTheTipOnAndroid() {
        val rows = About.entries("2.7.0", 12)
        assertEquals(
            listOf(
                "Meterkat",
                "Version 2.7.0 (build 12)",
                "Tracks your AI plan usage.",
                "Made by Sahil Saleem",
                "Privacy policy",
                "Send feedback",
                "Open-source licences",
                "Source code on GitHub ↗",
                "Leave a tip ↗",
            ),
            rows.map {
                when (it) {
                    is AboutEntry.Header -> it.name
                    is AboutEntry.Line -> it.text
                    is AboutEntry.Link -> it.text
                    is AboutEntry.Licences -> it.title
                }
            },
        )
        val links = rows.filterIsInstance<AboutEntry.Link>().associate { it.text to it.url }
        assertEquals("https://pay.ziina.com/sahil", links["Leave a tip ↗"])
        assertEquals("https://github.com/SahilUX/meterkat", links["Source code on GitHub ↗"])
        assertEquals("mailto:support@sahilsaleem.com?subject=Meterkat%20feedback", links["Send feedback"])
        assertEquals(listOf("Archivo (OFL 1.1)", "Meterkat (AGPL-3.0)"), rows.filterIsInstance<AboutEntry.Licences>().single().items)
        assertFalse(About.entries("2.7.0", 12, includeTip = false).any { it is AboutEntry.Link && it.url == About.TIP })
    }
}
