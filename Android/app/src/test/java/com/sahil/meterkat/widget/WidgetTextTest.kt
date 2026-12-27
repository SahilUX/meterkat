package com.sahil.meterkat.widget

import com.sahil.meterkat.model.ProviderUsage
import com.sahil.meterkat.model.UsageWindow
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class WidgetTextTest {
    private val now = Instant.parse("2026-12-22T12:00:00Z")

    private fun window(id: String, label: String, kind: String = "model", percent: Double = 10.0, resetsAt: String? = null) =
        UsageWindow(id, kind, label, percent, resetsAt)

    private fun provider(vararg windows: UsageWindow, id: String = "claude") =
        ProviderUsage(id, "Claude", status = "ok", windows = windows.toList())

    @Test fun listsEveryLimitInTheIphoneOrder() {
        val usage = provider(
            window("key_limit", "Key limit", "credit"), window("weekly_fable", "Fable"), window("monthly", "Monthly", "monthly"),
            window("weekly", "Weekly", "weekly"), window("new_window", "New", "other"), window("five_hour", "5-hour", "session"))
        assertEquals(listOf("five_hour", "weekly", "weekly_fable", "monthly", "key_limit", "new_window"), widgetWindows(usage).map { it.id })
        assertEquals("five_hour", widgetHeadline(usage)?.id)
        assertEquals("weekly", widgetHeadline(provider(window("weekly_fable", "Fable"), window("weekly", "Weekly", "weekly")))?.id)
        assertNull(widgetHeadline(provider()))
    }

    @Test fun namesMatchTheIphone() {
        assertEquals("Week", widgetShortLabel(window("weekly", "Weekly")))
        assertEquals("2.5 Pro", widgetShortLabel(window("daily_gemini-2.5-pro", "Gemini 2.5 Pro")))
        assertEquals("Chat", widgetShortLabel(window("monthly_chat", "Monthly chat")))
        for ((id, label, name) in listOf(
            Triple("five_hour", "5-hour", "5-hour limit"), Triple("weekly", "Weekly", "Weekly limit"),
            Triple("weekly_fable", "Fable", "Fable weekly"), Triple("monthly", "Premium requests", "Monthly limit"),
            Triple("daily", "Free requests", "Daily limit"), Triple("daily_gemini-2.5-pro", "Gemini 2.5 Pro", "Gemini 2.5 Pro daily"),
            Triple("monthly_chat", "Chat", "Chat monthly"), Triple("key_limit", "Key limit", "Key credit limit")))
            assertEquals(name, widgetWindowName(window(id, label), "claude"))
        assertEquals("3-day limit", widgetWindowName(window("window_259200", "3-day", "other"), null))
        assertEquals("Window_9", widgetWindowName(window("window_9", "", "other"), null))
    }

    @Test fun aMissingLimitUsesItsSavedName() {
        val id = "weekly_retired"
        assertEquals("Retired weekly", widgetSelectedLimitName(provider(), id, "Retired weekly"))
        assertEquals("New label weekly", widgetSelectedLimitName(provider(window(id, "New label")), id, "Retired weekly"))
        assertEquals("Weekly limit", widgetSelectedLimitName(provider(), "weekly", null))
    }

    @Test fun tinyLabelsMatchTheIphone() {
        for ((id, label, tiny) in listOf(
            Triple("five_hour", "5-hour", "5h"), Triple("weekly", "Weekly", "Wk"), Triple("key_limit", "Key limit", "Key"),
            Triple("weekly_fable", "Fable", "Fable"), Triple("window_259200", "3-day", "3d"), Triple("w", "Spark 3-day", "3d"),
            Triple("daily_a", "Gemini 2.5 Pro", "Pro"), Triple("daily_b", "2.5 Flash-Lite", "Lite"),
            Triple("monthly_chat", "Monthly chat", "Chat"), Triple("m", "Completions", "Compl")))
            assertEquals(tiny, widgetTinyLabel(window(id, label)))
    }

    @Test fun aNearlyUsedUpItemIsNeverTheHiddenOne() {
        fun rows(count: Int, vararg percents: Int) = widgetRows(percents.toList(), count) { it >= 90 }
        assertEquals(listOf(5, 20), rows(2, 5, 20, 89))
        assertEquals(listOf(5, 91), rows(2, 5, 20, 30, 91))
        assertEquals(listOf(95, 100), rows(2, 5, 95, 100))
        assertEquals(listOf(5, 95), rows(5, 5, 95))
        assertEquals(emptyList<Int>(), rows(0, 100))
    }

    @Test fun aProviderShowsItsHeadlineUnlessAnotherLimitIsAlmostOut() {
        fun face(vararg percents: Double) = widgetFace(provider(window("five_hour", "5-hour", "session", percents[0]),
            window("weekly", "Weekly", "weekly", percents[1]), window("monthly", "Monthly", "monthly", percents[2])), now)?.id
        assertEquals("five_hour", face(30.0, 80.0, 40.0))
        assertEquals("weekly", face(30.0, 100.0, 95.0))
        assertEquals("five_hour", face(95.0, 95.0, 0.0))
    }

    @Test fun theLimitClosestToRunningOutLeads() {
        val claude = provider(window("weekly", "Weekly", percent = 80.0), window("five_hour", "5-hour", "session", 20.0))
        val copilot = provider(window("monthly", "Monthly", percent = 62.0), id = "copilot")
        val none = provider(id = "deepseek")
        assertEquals("copilot", widgetLead(listOf(claude, copilot, none), now)?.first?.id)
        assertNull(widgetLead(listOf(none), now))
        assertEquals(listOf("claude", "copilot", "deepseek"),
            widgetProviders(listOf(none, claude, copilot, none.copy(id = "zai", status = "not_signed_in"))).map { it.id })
    }

    @Test fun resetsAndValues() {
        val passed = window("weekly", "Weekly", percent = 50.0, resetsAt = "2026-12-22T11:00:00Z")
        val later = passed.copy(resetsAt = "2026-12-25T06:00:00Z", percent = 112.0)
        assertEquals("2d 18h", widgetCountdown(later, now))
        assertEquals("Resets in 2d 18h", widgetReset(later, now))
        assertEquals("Reset", widgetReset(passed, now))
        val soon = later.copy(resetsAt = now.plusSeconds(30).toString())
        assertEquals("1m", widgetCountdown(soon, now))
        assertEquals("Resets in 1m", widgetReset(soon, now))
        assertEquals("—", widgetCountdown(window("weekly", "Weekly"), now))
        assertEquals("No reset time", widgetReset(window("weekly", "Weekly"), now))
        assertEquals("112%", widgetValue(later, false, now))
        assertEquals("0%", widgetValue(later, true, now))
        assertEquals("0%", widgetValue(passed, false, now))
    }

    @Test fun cacheLines() {
        assertEquals("Cached · just now", widgetCacheAge(now, now))
        assertEquals("Cached · 5 min ago", widgetCacheAge(now.minusSeconds(300), now))
        assertEquals("Cached · 2 d ago", widgetCacheAge(now.minusSeconds(2 * 86400), now))
        fun reading(name: String, minutes: Long, old: Boolean = true) = WidgetReading(name, now.minusSeconds(minutes * 60), old)
        assertNull(widgetCacheLine(listOf(reading("Claude", 0, false)), now))
        assertEquals("Cached · 20 min ago", widgetCacheLine(listOf(reading("Claude", 20)), now))
        assertEquals("Claude cached · 20 min ago", widgetCacheLine(listOf(reading("Claude", 20), reading("ChatGPT", 0, false)), now))
        assertEquals("2 cached · up to 2 hr ago", widgetCacheLine(
            listOf(reading("Claude", 20), reading("ChatGPT", 120), reading("Z.ai", 0, false)), now))
    }
}
