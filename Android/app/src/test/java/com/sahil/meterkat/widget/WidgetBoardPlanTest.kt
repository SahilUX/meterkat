package com.sahil.meterkat.widget

import com.sahil.meterkat.model.ProviderUsage
import com.sahil.meterkat.model.UsageWindow
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WidgetBoardPlanTest {
    private val now = Instant.parse("2026-12-22T12:00:00Z")
    private val same = { sp: Float -> sp }

    private fun window(id: String, label: String, percent: Double = 10.0) = UsageWindow(id, "model", label, percent)

    private fun plan(height: Int, vararg windows: Int) = boardPlan(height.toFloat(), windows.toList(), BoardStyle.entries, same)

    @Test fun theRoomiestListThatShowsEveryProviderWins() {
        assertEquals(BoardStyle.SECTIONS, plan(340, 3, 2).style)
        assertEquals(BoardStyle.DENSE, plan(140, 3, 2).style)
        assertEquals(BoardStyle.SUMMARY_RESETS, plan(95, 3, 2).style)
        assertEquals(BoardStyle.SUMMARY, plan(45, 3, 2).style)
        for (height in listOf(45, 95, 140, 340)) assertEquals(2, plan(height, 3, 2).shown)
    }

    @Test fun providersThatDoNotFitAreCountedOnTheirOwnLine() {
        val all = IntArray(12) { 2 }
        for (height in 20..300) {
            val plan = plan(height, *all)
            assertTrue("$height: $plan", plan.shown in 0..12)
            if (plan.shown < 12) assertTrue(plan.shown * (14 * 1.38f + 1) + 12 * 1.38f <= height + 0.01f)
        }
        assertEquals(0, plan(5, 1, 1).shown)
    }

    @Test fun aNearlyUsedUpItemIsNeverTheHiddenOne() {
        assertEquals(listOf(1, 2), widgetPick(listOf(5.0, 95.0, 100.0), 2))
        assertEquals(listOf(2), widgetPick(listOf(5.0, 95.0, 100.0), 1))
        assertEquals(listOf(0, 3), widgetPick(listOf(5.0, 20.0, 30.0, 91.0), 2))
        assertEquals(listOf(0, 1), widgetPick(listOf(5.0, 20.0, 89.0), 2))
        assertEquals(listOf(0, 1, 2), widgetPick(listOf(5.0, 95.0, 100.0), 5))
        assertEquals(emptyList<Int>(), widgetPick(listOf(100.0), 0))
    }

    @Test fun shorterCacheLinesKeepTheAge() {
        fun lines(minutes: Long) = widgetCacheLines("2 cached", now.minusSeconds(minutes * 60), now)
        assertEquals(listOf("2 cached", "Cached · 5m", "5m old"), lines(5))
        assertEquals("3h old", lines(200).last())
        assertEquals("2d old", lines(3000).last())
        assertEquals("Cached", widgetCacheLines("Cached", null, now).last())
    }

    @Test fun theLimitClosestToRunningOutLeads() {
        val claude = ProviderUsage("claude", "Claude", status = "ok",
            windows = listOf(window("weekly", "Weekly", 90.0), UsageWindow("five_hour", "session", "5-hour", 20.0)))
        val copilot = ProviderUsage("copilot", "GitHub Copilot", status = "ok", windows = listOf(window("monthly", "Monthly", 62.0)))
        val none = ProviderUsage("deepseek", "DeepSeek", status = "ok")
        assertEquals("copilot", widgetLead(listOf(claude, copilot, none), now)?.first?.id)
        assertNull(widgetLead(listOf(none), now))
        assertEquals(listOf("claude", "copilot", "deepseek"),
            boardProviders(listOf(none, claude, copilot, none.copy(id = "zai", status = "not_signed_in"))).map { it.id })
    }

    @Test fun aRowWithRoomForOneLimitShowsTheUsedUpOne() {
        fun ids(count: Int, vararg percents: Double) = SummaryCells.shown(ProviderUsage("zai", "Z.ai", status = "ok", windows = listOf(
            UsageWindow("five_hour", "session", "5-hour", percents[0]), window("weekly", "Weekly", percents[1]),
            window("monthly", "Monthly", percents[2]))), count, now).map { it.id }
        assertEquals(listOf("five_hour"), ids(1, 30.0, 80.0, 40.0))
        assertEquals(listOf("weekly"), ids(1, 30.0, 100.0, 95.0))
        assertEquals(listOf("five_hour", "monthly"), ids(2, 30.0, 80.0, 95.0))
    }

    @Test fun tinyLabelsMatchTheIphone() {
        for ((id, label, tiny) in listOf(
            Triple("five_hour", "5-hour", "5h"), Triple("weekly", "Weekly", "Wk"), Triple("key_limit", "Key limit", "Key"),
            Triple("weekly_fable", "Fable", "Fable"), Triple("window_259200", "3-day", "3d"), Triple("w", "Spark 3-day", "3d"),
            Triple("daily_a", "Gemini 2.5 Pro", "Pro"), Triple("daily_b", "2.5 Flash-Lite", "Lite"),
            Triple("monthly_chat", "Monthly chat", "Chat"), Triple("m", "Completions", "Compl")))
            assertEquals(tiny, widgetTinyLabel(window(id, label)))
    }

    @Test fun theCacheLineNamesWhatIsOld() {
        val old = now.minusSeconds(20 * 60)
        val older = now.minusSeconds(2 * 3600)
        assertNull(widgetCacheLine(listOf(Triple("Claude", now, false)), now))
        assertEquals("Cached · 20 min ago", widgetCacheLine(listOf(Triple("Claude", old, true)), now))
        assertEquals("Claude cached · 20 min ago", widgetCacheLine(listOf(Triple("Claude", old, true), Triple("Codex", now, false)), now))
        assertEquals("2 cached · up to 2 hr ago", widgetCacheLine(
            listOf(Triple("Claude", old, true), Triple("Codex", older, true), Triple("Z.ai", now, false)), now))
    }
}
