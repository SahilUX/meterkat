package com.sahil.meterkat.widget

import com.sahil.meterkat.model.ProviderUsage
import com.sahil.meterkat.model.UsageWindow
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class WidgetLimitsTest {
    private val now = Instant.parse("2026-12-22T12:00:00Z")

    private fun window(id: String, label: String, kind: String = "model", resetsAt: String? = null) =
        UsageWindow(id, kind, label, 10.0, resetsAt)

    private fun provider(vararg windows: UsageWindow) =
        ProviderUsage("claude", "Claude", status = "ok", windows = windows.toList())

    @Test fun listsEveryLimitInTheIphoneOrder() {
        val usage = provider(
            window("key_limit", "Key limit", "credit"), window("weekly_fable", "Fable"), window("monthly", "Monthly", "monthly"),
            window("weekly", "Weekly", "weekly"), window("new_window", "New", "other"), window("five_hour", "5-hour", "session"),
        )
        assertEquals(listOf("five_hour", "weekly", "weekly_fable", "monthly", "key_limit", "new_window"),
            widgetWindows(usage).map { it.id })
        assertEquals("five_hour", widgetHeadline(usage)?.id)
    }

    @Test fun aPlanWithoutASessionLeadsWithItsWeeklyLimit() {
        assertEquals("weekly", widgetHeadline(provider(window("weekly_fable", "Fable"), window("weekly", "Weekly", "weekly")))?.id)
        assertNull(widgetHeadline(provider()))
    }

    @Test fun rowLabelsDropWhatTheWidgetAlreadySays() {
        assertEquals("Week", widgetShortLabel(window("weekly", "Weekly")))
        assertEquals("2.5 Pro", widgetShortLabel(window("daily_gemini-2.5-pro", "Gemini 2.5 Pro")))
        assertEquals("Chat", widgetShortLabel(window("monthly_chat", "Monthly chat")))
        assertEquals("Fable", widgetShortLabel(window("weekly_fable", "Fable")))
        assertEquals("5-hour limit", widgetLeadLabel(window("five_hour", "5-hour")))
        assertEquals("3-day limit", widgetLeadLabel(window("window_259200", "3-day", "other")))
        assertEquals("Fable weekly", widgetLeadLabel(window("weekly_fable", "Fable")))
        assertEquals("Window_9", widgetLeadLabel(window("window_9", "", "other")))
    }

    private fun value(height: Float, width: Float, largest: Int = 36, digits: Int = 3, scale: Float = 1f) =
        widgetValue(height, width, largest, { it * scale }, { it * scale * (0.58f * digits + 0.75f) }, 29f * scale)

    @Test fun theMainValueShrinksToTheSpaceItHas() {
        assertEquals(WidgetValue(36, 36 * 1.36f, true), value(100f, 136f))
        assertEquals("one row high", 22, value(37f, 252f, largest = 44).size)
        assertEquals("130 dp wide", WidgetValue(28, 28 * 1.36f, true), value(72f, 106f))
        assertEquals("110 dp wide", WidgetValue(18, 18 * 1.36f, true), value(72f, 86f))
        assertEquals("large text drops the word before the value", false, value(72f, 86f, scale = 1.5f).showMode)
        assertEquals("never vanishes", 18, value(5f, 10f).size)
    }

    @Test fun rowCountdowns() {
        assertEquals("2d 18h", widgetCountdown(window("weekly", "Weekly", resetsAt = "2026-12-25T06:00:00Z"), now))
        assertEquals("Reset", widgetCountdown(window("weekly", "Weekly", resetsAt = "2026-12-22T11:00:00Z"), now))
        assertNull(widgetCountdown(window("weekly", "Weekly"), now))
    }

    @Test fun roomGoesToTheResetThenRowsThenTheUpdateTime() {
        assertEquals(WidgetFit(showReset = false, rows = 0, showFreshness = false), widgetFit(-10f, 3, stale = false))
        assertEquals(WidgetFit(showReset = true, rows = 2, showFreshness = false), widgetFit(56f, 3, stale = false))
        assertEquals(WidgetFit(showReset = true, rows = 2, showFreshness = true), widgetFit(72f, 2, stale = false))
    }

    @Test fun aStaleReadingSaysSoBeforeItListsMoreLimits() {
        assertEquals(WidgetFit(showReset = true, rows = 1, showFreshness = true), widgetFit(56f, 3, stale = true))
        assertEquals(WidgetFit(showReset = true, rows = 0, showFreshness = false), widgetFit(20f, 3, stale = true))
    }
}
