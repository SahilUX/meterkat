package com.sahil.meterkat.widget

import com.sahil.meterkat.model.ProviderUsage
import com.sahil.meterkat.model.UsageWindow
import java.time.Instant

/**
 * How the Overview and All Limits widgets list providers, roomiest first: a section with a line per
 * limit, the same without space between the lines, one line per provider with resets under the
 * values, and one line without them. Mirrors `AllLimitsWidgetLayout` in Shared.
 */
internal enum class BoardStyle { SECTIONS, DENSE, SUMMARY_RESETS, SUMMARY }

/** [shown] counts the providers listed and [gap] is the space in dp above each one after the first. */
internal data class BoardPlan(val style: BoardStyle, val shown: Int, val gap: Float)

/**
 * The roomiest of [styles] that lists every provider in [height] dp, or as many one-line providers as
 * fit with a "+2 more" line. [windowCounts] has each provider's number of limits.
 */
internal fun boardPlan(height: Float, windowCounts: List<Int>, styles: List<BoardStyle>, dp: (Float) -> Float): BoardPlan {
    val count = windowCounts.size
    for (style in styles) {
        val least = if (style == BoardStyle.SECTIONS) 8f else 4f
        val spare = height - windowCounts.sumOf { boardHeight(style, it, dp).toDouble() }.toFloat() - (count - 1) * least
        if (spare >= 0) return BoardPlan(style, count, least + (spare / count.coerceAtLeast(1)).coerceAtMost(6f))
    }
    val row = boardHeight(BoardStyle.SUMMARY, 1, dp)
    if (count * row + (count - 1) * 1 <= height) return BoardPlan(BoardStyle.SUMMARY, count, 1f)
    val shown = ((height - widgetLine(12, dp)) / (row + 1)).toInt().coerceIn(0, count - 1)
    return BoardPlan(BoardStyle.SUMMARY, shown, 1f)
}

private fun boardHeight(style: BoardStyle, windows: Int, dp: (Float) -> Float): Float {
    val rows = windows.coerceAtLeast(1)
    return when (style) {
        BoardStyle.SECTIONS -> widgetLine(14, dp) + rows * (widgetLine(14, dp) + 2)
        BoardStyle.DENSE -> widgetLine(14, dp) + rows * widgetLine(12, dp)
        BoardStyle.SUMMARY_RESETS -> widgetLine(14, dp) + widgetLine(12, dp)
        BoardStyle.SUMMARY -> widgetLine(14, dp)
    }
}

/** The provider and limit closest to running out, which leads the widget. Mirrors `WidgetText.leading` in Shared. */
internal fun widgetLead(providers: List<ProviderUsage>, now: Instant): Pair<ProviderUsage, UsageWindow>? =
    providers.mapNotNull { provider -> widgetHeadline(provider)?.let { provider to it } }
        .maxByOrNull { it.second.effectivePercent(now) }

/** Signed-in providers, the ones without limits last. Mirrors `WidgetText.visibleProviders` in Shared. */
internal fun boardProviders(providers: List<ProviderUsage>): List<ProviderUsage> =
    providers.filter { it.status != "not_signed_in" }.sortedBy { it.windows.isEmpty() }

/** Why a provider has no limits to show. */
internal fun widgetUnavailable(provider: ProviderUsage): String =
    when (provider.status) {
        "no_plan" -> "No plan limits"
        "ok" -> "Not on this plan"
        else -> provider.error ?: "Error"
    }

/** "5h", "Wk", "Fable", "Mo": the shortest name that still tells limits apart. Mirrors `WidgetText.tinyLabel` in Shared. */
internal fun widgetTinyLabel(window: UsageWindow): String {
    when (window.id) {
        "five_hour" -> return "5h"
        "weekly" -> return "Wk"
        "monthly" -> return "Mo"
        "daily" -> return "Day"
        "key_limit" -> return "Key"
    }
    length.matchEntire(window.label.substringAfterLast(' '))?.let { return it.groupValues[1] + it.groupValues[2].first() }
    val words = widgetShortLabel(window).split(' ', '-', '_').filter { it.isNotEmpty() }
    val word = words.lastOrNull { it.any(Char::isLetter) } ?: words.lastOrNull() ?: window.label
    return (if (word.length <= 6) word else word.take(5)).replaceFirstChar(Char::uppercase)
}

private val length = Regex("""(\d+(?:\.\d+)?)-(second|minute|hour|day)""")

/**
 * "Cached · 5 min ago", "Claude cached · 5 min ago" or "2 cached · up to 5 min ago" for the old readings
 * in [readings] (provider name, reading time, whether it is old), or null when all are fresh. Mirrors
 * `WidgetText.cacheLine` in Shared.
 */
internal fun widgetCacheLine(readings: List<Triple<String, Instant?, Boolean>>, now: Instant): String? {
    val cached = readings.filter { it.third }
    if (cached.isEmpty()) return null
    val times = cached.mapNotNull { it.second }
    var line = widgetCacheAge(times.minOrNull(), now)
    if (line != widgetCacheAge(times.maxOrNull(), now)) line = line.replace(" · ", " · up to ")
    if (cached.size == readings.size) return line
    val who = cached.singleOrNull()?.first?.takeIf { it.length <= 14 } ?: cached.size.toString()
    return who + " c" + line.drop(1)
}
