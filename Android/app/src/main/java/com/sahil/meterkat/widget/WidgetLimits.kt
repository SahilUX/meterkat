package com.sahil.meterkat.widget

import com.sahil.meterkat.model.ProviderUsage
import com.sahil.meterkat.model.UsageWindow
import com.sahil.meterkat.model.instant
import com.sahil.meterkat.model.providerNames
import com.sahil.meterkat.model.title
import java.time.Instant

/**
 * Every limit a provider reports in the order the iPhone widgets use: 5-hour, weekly, per-model
 * weekly, monthly, daily, credit, then anything newer. Mirrors `WidgetText.windows(of:)` in Shared.
 */
internal fun widgetWindows(provider: ProviderUsage): List<UsageWindow> = provider.windows.sortedBy(::widgetRank)

/** The limit that leads a provider's widget: its session limit, or the first in display order. */
internal fun widgetHeadline(provider: ProviderUsage): UsageWindow? =
    widgetWindows(provider).let { ordered -> ordered.firstOrNull { it.kind == "session" } ?: ordered.firstOrNull() }

private fun widgetRank(window: UsageWindow): Int =
    when {
        window.id == "five_hour" -> 0
        window.id.startsWith("five_hour_") -> 1
        window.id == "weekly" -> 10
        window.id.startsWith("weekly_") -> 20
        window.id == "monthly" -> 30
        window.id.startsWith("monthly_") -> 31
        window.id == "daily" -> 40
        window.id.startsWith("daily_") -> 41
        window.id == "key_limit" -> 50
        window.kind == "model" -> 20
        else -> 60
    }

/** "5-hour limit" or "3-day limit" under the provider's name. */
internal fun widgetLeadLabel(window: UsageWindow): String =
    when {
        window.id == "five_hour" -> "5-hour limit"
        window.label.isBlank() -> widgetShortLabel(window)
        window.id.startsWith("window_") && "limit" !in window.label.lowercase() -> "${window.title} limit"
        else -> window.title
    }

/** "Week", "Fable" or "2.5 Pro": a compact row's label, without the words its widget already implies. */
internal fun widgetShortLabel(window: UsageWindow): String =
    when (window.id) {
        "five_hour" -> "5h"
        "weekly" -> "Week"
        "monthly" -> "Month"
        "daily" -> "Day"
        "key_limit" -> "Key limit"
        else -> {
            val words = window.label.split(' ').filter { it.isNotEmpty() }
            val name = words.dropWhile { it.lowercase() in impliedWords }.ifEmpty { words.takeLast(1) }.joinToString(" ")
            name.ifEmpty { window.id }.replaceFirstChar { it.uppercase() }
        }
    }

private val impliedWords =
    providerNames.values.map { it.lowercase() }.toSet() + setOf("5-hour", "daily", "weekly", "monthly")

/** "2d 18h", "Reset" once it has passed, or null when the provider names no reset. */
internal fun widgetCountdown(window: UsageWindow, now: Instant): String? {
    val reset = instant(window.resetsAt) ?: return null
    return if (reset <= now) "Reset" else com.sahil.meterkat.ui.countdown(reset, now)
}

/** The main value's text size in sp, the height it takes in dp, and whether "used" or "left" fits beside it. */
internal data class WidgetValue(val size: Int, val height: Float, val showMode: Boolean)

/**
 * The largest main value that fits [height] by [width] dp, up to [largest] sp. "used" or "left"
 * gives way only when even the smallest value leaves no room for it. [dp] converts a text size,
 * [percentWidth] measures the value at a size, and [modeWidth] is the word's width.
 */
internal fun widgetValue(
    height: Float,
    width: Float,
    largest: Int,
    dp: (Float) -> Float,
    percentWidth: (Int) -> Float,
    modeWidth: Float,
): WidgetValue {
    fun tall(size: Int) = dp(size.toFloat()) * 1.36f
    val sizes = listOf(44, 36, 28, 22, 18).filter { it <= largest && tall(it) <= height }.ifEmpty { listOf(18) }
    // A few dp to spare: the widget's own text can measure slightly wider.
    sizes.firstOrNull { percentWidth(it) + modeWidth + 3 <= width }?.let { return WidgetValue(it, tall(it), true) }
    val size = sizes.firstOrNull { percentWidth(it) + 3 <= width } ?: sizes.last()
    return WidgetValue(size, tall(size), false)
}

/** What fits under a widget's main value. */
internal data class WidgetFit(val showReset: Boolean, val rows: Int, val showFreshness: Boolean)

/**
 * Shares [available] dp between the reset line, [others] compact rows and the "Updated" line. A
 * stale reading keeps its line before any row does; a fresh one only uses what is left.
 */
internal fun widgetFit(available: Float, others: Int, stale: Boolean, line: Float = 18f): WidgetFit {
    var left = available
    val reserve = if (stale) line else 0f
    val showReset = left >= line
    if (showReset) left -= line
    val staleLine = stale && left >= reserve
    if (staleLine) left -= reserve
    val rows = (left / line).toInt().coerceIn(0, others)
    left -= rows * line
    return WidgetFit(showReset, rows, staleLine || (!stale && left >= line))
}
