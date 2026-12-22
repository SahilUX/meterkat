package com.sahil.meterkat.widget

import com.sahil.meterkat.model.ProviderUsage
import com.sahil.meterkat.model.UsageWindow
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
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

    private val claude = listOf(
        WidgetRowText("5h", "3h 38m", "25%"), WidgetRowText("Week", "2d 18h", "40%"), WidgetRowText("Fable", "2d 18h", "13%"))
    private val five = claude + WidgetRowText("Opus", "2d 18h", "8%") + WidgetRowText("Month", "12d 4h", "31%")

    /** Plans a widget of [width] by [height] dp with the padding and header the widget has at that size. */
    private fun plan(width: Int, height: Int, limits: List<WidgetRowText>, stale: Boolean = false, scale: Float = 1f): WidgetPlan {
        val measure = { text: String, sp: Int, bold: Boolean -> text.length * sp * scale * if (bold) 0.6f else 0.52f }
        val room = width - if (width < 130) 16f else 24f
        return widgetPlan(room, height - if (height < 150) 16f else 24f, limits,
            "Resets in 3h 38m", listOf("5-hour · resets in 3h 38m", "5-hour · 3h 38m", "5-hour"), "used",
            if (stale) "Cached · 20 min ago" else null, true, "Claude", "5h", { it * scale },
            // The logo, and the refresh icon where the widget is large enough for it.
            room - 16 - (if (width >= 150 && height >= 96) 24 else 0) - (if (stale) 16 else 0), measure)
    }

    /** The height the widget draws [plan] at, in dp, without its padding. */
    private fun drawn(plan: WidgetPlan, scale: Float): Float {
        fun line(sp: Int) = widgetLine(sp) { it * scale }
        val rows = plan.shown - if (plan.value == null) 0 else 1
        return (if (plan.header == WidgetHeader.NONE) 0f else line(plan.label)) +
            (if (plan.style == WidgetStyle.FULL) line(plan.body) + (if (rows > 0) 4 else 0) else 0f) +
            (plan.value?.let(::line) ?: 0f) + (if (plan.meta != null) line(plan.body) else 0f) +
            (if (plan.showCache) line(plan.body) else 0f) + rows * (line(plan.label) + plan.gap)
    }

    @Test fun everyLimitShowsWithItsResetAtTheSizesPeopleUse() {
        for ((width, height) in listOf(160 to 130, 160 to 180, 300 to 220)) for (count in 1..3) {
            val plan = plan(width, height, claude.take(count))
            assertEquals("$count at ${width}x$height", count, plan.shown)
            assertTrue("resets of $count at ${width}x$height", plan.resets.all { it } && plan.meta != null && "3h 38m" in plan.meta!!)
            assertEquals("$count at ${width}x$height", WidgetModePlace.VALUE, plan.mode)
        }
        for (count in 1..3) assertEquals("the iPhone's layout", WidgetStyle.FULL, plan(160, 180, claude.take(count)).style)
        assertEquals("the iPhone's number size", 36, plan(160, 180, claude).value)
    }

    @Test fun manyLimitsKeepTheLargeNumberAndRoomBetweenRows() {
        for (count in 4..5) for ((width, height) in listOf(160 to 130, 160 to 180)) {
            val plan = plan(width, height, five.take(count))
            assertEquals("$count at ${width}x$height", 3, plan.shown)
            assertEquals(plan(width, height, claude).copy(resets = plan.resets), plan)
        }
        assertEquals("a wide widget has room for all", 5, plan(300, 220, five).shown)
    }

    @Test fun aNearlyUsedUpLimitIsNeverTheHiddenOne() {
        assertEquals(listOf(0, 1, 2, 3, 4), widgetOrder(5, 3, emptySet()))
        assertEquals(listOf(0, 1, 2, 3, 4), widgetOrder(5, 3, setOf(1)))
        assertEquals(listOf(0, 1, 4, 2, 3), widgetOrder(5, 3, setOf(4)))
        assertEquals(listOf(0, 3, 4, 1, 2), widgetOrder(5, 3, setOf(3, 4)))
        assertEquals("the lead stays", listOf(0, 1, 2, 3, 4), widgetOrder(5, 1, setOf(4)))
        assertEquals(listOf(0, 1, 2), widgetOrder(3, 5, setOf(2)))
    }

    @Test fun aShortWidgetListsItsLimitsInsteadOfHidingThem() {
        val row = plan(276, 102, claude)
        assertNull(row.value)
        assertEquals(3, row.shown)
        assertTrue(row.resets.all { it })
        assertEquals(WidgetModePlace.ROWS, row.mode)
        assertEquals("the smallest size drops resets before a limit", 2, plan(110, 72, claude).shown)
        assertFalse(plan(110, 72, claude).resets.any { it })
    }

    @Test fun aLongRowDropsOnlyItsOwnReset() {
        val long = claude.take(2) + WidgetRowText("Opus Extended Thinking", "2d 18h", "100%")
        assertEquals(listOf(true, false), plan(160, 180, long).resets)
    }

    @Test fun oneLimitGetsTheWholeWidget() {
        assertTrue(plan(160, 180, claude.take(1)).value!! >= 36)
        val smallest = plan(110, 72, claude.take(1))
        assertEquals(1, smallest.shown)
        assertTrue(smallest.value != null)
    }

    @Test fun largeTextKeepsAValueAndNeverOverflows() {
        val sizes = listOf(110 to 72, 110 to 102, 130 to 102, 160 to 130, 160 to 180, 276 to 102, 300 to 220)
        for (scale in listOf(1f, 1.3f, 1.5f, 1.8f, 2f)) for ((width, height) in sizes) for (count in 1..5) for (stale in listOf(false, true)) {
            val plan = plan(width, height, five.take(count), stale, scale)
            val room = height - if (height < 150) 16f else 24f
            assertTrue("$count, $scale at ${width}x$height: $plan", plan.shown >= 1 && plan.gap >= 0f && drawn(plan, scale) <= room)
            if (plan.header != WidgetHeader.NONE)
                assertTrue("used is said, $count, $scale at ${width}x$height: $plan", plan.mode != WidgetModePlace.NONE)
        }
        assertEquals("never vanishes", 1, plan(40, 20, five).shown)
    }

    @Test fun aStaleReadingSaysSoWhenThereIsRoomButKeepsEveryLimit() {
        assertTrue(plan(300, 220, claude, stale = true).showCache)
        assertEquals(3, plan(160, 130, claude, stale = true).shown)
    }

    @Test fun aLeadingNumberAlwaysKeepsItsName() {
        for (scale in listOf(1f, 1.5f, 1.8f, 2f)) for (count in 1..5)
            for ((width, height) in listOf(110 to 72, 130 to 102, 160 to 130, 160 to 180)) {
                val plan = plan(width, height, five.take(count), scale = scale)
                if (plan.value != null && plan.meta == null)
                    assertTrue("$count, $scale at ${width}x$height: $plan",
                        plan.header == WidgetHeader.NAME_AND_LIMIT || plan.header == WidgetHeader.LIMIT)
            }
    }

    @Test fun cacheAge() {
        assertEquals("Cached · just now", widgetCacheAge(now, now))
        assertEquals("Cached · 5 min ago", widgetCacheAge(now.minusSeconds(300), now))
        assertEquals("Cached · 3 hr ago", widgetCacheAge(now.minusSeconds(3 * 3600), now))
        assertEquals("Cached · 2 d ago", widgetCacheAge(now.minusSeconds(2 * 86400), now))
    }

    @Test fun theLineUnderTheValue() {
        assertEquals(listOf("5-hour · resets in 3h", "5-hour · 3h", "5-hour"),
            widgetMetaLines(window("five_hour", "5-hour", resetsAt = "2026-12-22T15:00:00Z"), now).map { it.replace("3h 0m", "3h") })
        assertEquals(listOf("Fable weekly"), widgetMetaLines(window("weekly_fable", "Fable"), now))
    }

    @Test fun rowCountdowns() {
        assertEquals("2d 18h", widgetCountdown(window("weekly", "Weekly", resetsAt = "2026-12-25T06:00:00Z"), now))
        assertEquals("Reset", widgetCountdown(window("weekly", "Weekly", resetsAt = "2026-12-22T11:00:00Z"), now))
        assertNull(widgetCountdown(window("weekly", "Weekly"), now))
    }
}
