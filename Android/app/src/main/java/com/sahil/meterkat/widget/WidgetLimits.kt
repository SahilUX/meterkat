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

/** The compact layout's line under the value, best first: "5-hour · resets in 3h 38m", "5-hour · 3h 38m", "5-hour". */
internal fun widgetMetaLines(window: UsageWindow, now: Instant): List<String> {
    val name = widgetLeadLabel(window).removeSuffix(" limit")
    val countdown = widgetCountdown(window, now) ?: return listOf(name)
    val full = if (countdown == "Reset") "$name · reset, awaiting update" else "$name · resets in $countdown"
    return listOf(full, "$name · ${countdown.replaceFirstChar { it.lowercase() }}", name)
}

/** "Cached · 5 min ago". Mirrors `WidgetText.cacheAge` in Shared. */
internal fun widgetCacheAge(since: Instant?, now: Instant): String {
    val minutes = java.time.Duration.between(since ?: return "Cached", now).toMinutes().coerceAtLeast(0)
    return when {
        minutes < 1 -> "Cached · just now"
        minutes < 60 -> "Cached · $minutes min ago"
        minutes < 1440 -> "Cached · ${minutes / 60} hr ago"
        else -> "Cached · ${minutes / 1440} d ago"
    }
}

/** One limit as a widget row. [countdown] is null when the provider names no reset. */
internal data class WidgetRowText(val label: String, val countdown: String?, val percent: String)

/** Where "used" or "left" is written. */
internal enum class WidgetModePlace { VALUE, ROWS, HEADER, NONE }

/**
 * What the header says next to the logo. [MODE] is "Used" or "Left" where the provider's name leaves
 * no room for the word, and [NONE] is no header at all, for a widget one line tall.
 */
internal enum class WidgetHeader { NAME, NAME_AND_LIMIT, LIMIT, MODE, NONE }

/**
 * [FULL] is the iPhone's small widget (`ProviderLimitsWidgetLayout` in Shared): name, limit, value,
 * reset, rows. Android offers shorter and narrower sizes than the iPhone, so [COMPACT] moves the
 * limit's name onto the reset line, and [LIST] makes every limit a row.
 */
internal enum class WidgetStyle { LIST, COMPACT, FULL }

/**
 * How a widget arranges its limits. [value] is the leading number's size in sp, null in a list.
 * [meta] is the line under it; null means there is no room and the header names the limit.
 * [shown] counts the limits drawn, the lead included. [body] is the small text's size in sp and
 * [label] the size of names and row values. [resets] says which rows show their reset time. [gap] is spare height in dp to put above each row.
 */
internal data class WidgetPlan(
    val style: WidgetStyle,
    val header: WidgetHeader,
    val value: Int?,
    val body: Int,
    val label: Int,
    val meta: String?,
    val shown: Int,
    val resets: List<Boolean>,
    val mode: WidgetModePlace,
    val showCache: Boolean,
    val gap: Float,
)

/**
 * The order to draw [count] limits in when only [shown] fit: one in [urgent] that would be hidden takes the
 * place of the last shown one that isn't. The leading limit stays, and the shown ones keep their order.
 */
internal fun widgetOrder(count: Int, shown: Int, urgent: Set<Int>): List<Int> {
    val visible = (0 until minOf(shown, count)).toMutableList()
    for (index in (shown until count).filter { it in urgent }) {
        val out = visible.drop(1).lastOrNull { it !in urgent } ?: break
        visible -= out
        visible += index
    }
    visible.sort()
    return visible + ((0 until count) - visible.toSet())
}

/** A text line's height in dp; the font's own padding is part of it. [dp] converts a text size. */
internal fun widgetLine(sp: Int, dp: (Float) -> Float): Float = dp(sp.toFloat()) * 1.38f

/**
 * The arrangement of [limits] that fits [width] by [height] dp (inside the padding) and keeps the
 * most. A limit outranks "used" or "left", which outranks the provider's name, then reset times, then
 * the iPhone's look; text sizes come last.
 *
 * [reset] is the leading limit's reset line and [metas] what replaces it in the compact layout, best
 * first, the last one without a reset. [cache] is the line for an old reading, null for a fresh one.
 * [headerWidth] is what the header has for text beside its icons, [name] the provider and [limitName]
 * the leading limit there.
 * [textWidth] measures a text in dp at a size in sp, bold or not.
 */
internal fun widgetPlan(
    width: Float,
    height: Float,
    limits: List<WidgetRowText>,
    reset: String,
    metas: List<String>,
    mode: String,
    cache: String?,
    allowList: Boolean,
    name: String,
    limitName: String,
    dp: (Float) -> Float,
    headerWidth: Float,
    textWidth: (String, Int, Boolean) -> Float,
): WidgetPlan {
    val plans = mutableListOf<WidgetPlan>()
    fun line(sp: Int) = widgetLine(sp, dp)
    fun fits(text: String, sp: Int) = textWidth(text, sp, false) + 3 <= width

    for (body in if (width >= 230) listOf(14, 12) else listOf(12)) {
        val word = 4 + textWidth(mode, body, false)

        /** The best of [options] that fits the header, with "used" or "left" unless [place] already has it. */
        fun header(options: List<WidgetHeader>, place: WidgetModePlace, label: Int, count: Int): Pair<WidgetHeader, WidgetModePlace>? {
            val more = if (count < limits.size) 4 + textWidth("+9", body, false) else 0f
            fun fits(option: WidgetHeader, extra: Float) = 3 + extra + textWidth(when (option) {
                WidgetHeader.NAME -> name
                WidgetHeader.NAME_AND_LIMIT -> widgetLimitLabel(name, limitName)
                WidgetHeader.LIMIT -> limitName
                else -> mode
            }, label, true) <= headerWidth
            if (place == WidgetModePlace.NONE) {
                options.firstOrNull { fits(it, word + more) }?.let { return it to WidgetModePlace.HEADER }
                // "Used" or "left" outranks "+2"; the widget draws both when they fit.
                if (WidgetHeader.NAME in options && fits(WidgetHeader.MODE, 0f)) return WidgetHeader.MODE to WidgetModePlace.HEADER
            }
            // A provider's name may be shortened; a limit's may not.
            return (options.firstOrNull { fits(it, more) } ?: WidgetHeader.NAME.takeIf { it in options })?.let { it to place }
        }
        val named = listOf(WidgetHeader.NAME_AND_LIMIT, WidgetHeader.LIMIT)
        val plain = listOf(WidgetHeader.NAME)

        fun rowFits(row: WidgetRowText, label: Int, reset: Boolean, words: Boolean) =
            // A long name may be shortened, so only its first part has to fit.
            minOf(textWidth(row.label, body, false), 64f) + 8 + textWidth(row.percent, label, true) +
                (if (words) word else 0f) +
                (if (reset && row.countdown != null) 4 + textWidth(row.countdown, body, false) else 0f) + 3 <= width

        // As on the iPhone, a row that is too long drops its own reset time and the others keep theirs.
        fun resets(rows: List<WidgetRowText>, label: Int, words: Boolean) =
            rows.map { it.countdown != null && rowFits(it, label, reset = true, words) }

        fun add(plan: WidgetPlan, used: Float) {
            for (showCache in if (cache != null && fits(cache, body)) listOf(true, false) else listOf(false)) {
                val spare = height - used - if (showCache) line(body) else 0f
                if (spare < 0) continue
                val gaps = (plan.shown + if (showCache) 1 else 0).coerceAtLeast(1)
                plans += plan.copy(showCache = showCache,
                    gap = if (plan.style == WidgetStyle.FULL) 2f else (spare / gaps).coerceAtMost(6f))
            }
        }

        for (value in listOf(44, 36, 28, 24, 22, 18)) {
            if (value > 36 && width < 230) continue
            val number = textWidth(limits.first().percent, value, true) + 3
            if (number > width) continue
            val place = if (number + word <= width) WidgetModePlace.VALUE else WidgetModePlace.NONE
            val short = metas.firstOrNull { fits(it, body) } ?: metas.last()
            for (count in limits.indices) {
                val rows = limits.subList(1, count + 1)
                val label = body + 2
                if (fits(reset, body)) header(plain, place, label, count + 1)?.let { (top, where) -> add(
                    WidgetPlan(WidgetStyle.FULL, top, value, body, label, reset, count + 1,
                        resets(rows, label, words = false), where, false, 0f),
                    line(label) + line(body) + 5 + line(value) + line(body) +
                        if (count > 0) 6 + count * (line(label) + 2) else 0f) }
                // Without the line under the number, the header has to name the limit.
                for (meta in listOf(short, null)) {
                    val (top, where) = header(if (meta == null) named else plain, place, body, count + 1) ?: continue
                    add(WidgetPlan(WidgetStyle.COMPACT, top, value, body, body, meta, count + 1,
                            resets(rows, body, words = false), where, false, 0f),
                        line(body) + line(value) + (if (meta == null) 0f else line(body)) + count * line(body))
                }
            }
        }
        // A single limit is a list only where a large number leaves no room to say "used" or "left".
        if (if (limits.size > 1) allowList else plans.none { it.mode != WidgetModePlace.NONE }) for (count in 1..limits.size) {
            val rows = limits.take(count)
            fun list(words: Boolean) {
                val (top, where) = header(plain, if (words) WidgetModePlace.ROWS else WidgetModePlace.NONE, body, count) ?: return
                add(WidgetPlan(WidgetStyle.LIST, top, null, body, body, null, count, resets(rows, body, words), where, false, 0f),
                    (count + 1) * line(body))
            }
            if (rows.all { rowFits(it, body, reset = false, words = true) }) list(true)
            list(false)
        }
    }
    fun resets(plan: WidgetPlan): Int {
        val lead = if (plan.value != null && plan.meta != null && (metas.size == 1 || plan.meta != metas.last())) 1 else 0
        return lead + plan.resets.count { it }
    }
    // From four limits on, a large number and room between the rows beat showing every limit: "+2" says the rest.
    // The iPhone's layout comes first, whichever shows more rows.
    val roomy = listOf(WidgetStyle.FULL, WidgetStyle.COMPACT, WidgetStyle.LIST).map { style ->
        plans.filter { it.style == style && it.shown >= 3 && it.mode != WidgetModePlace.NONE && it.gap >= 2f &&
                (it.value == null || it.value >= 28 && it.meta != null) }
    }.firstOrNull { it.isNotEmpty() }.orEmpty()
    return (if (allowList && limits.size > 3 && roomy.isNotEmpty()) roomy else plans).maxWithOrNull(compareBy<WidgetPlan>(
        { it.shown },
        { it.mode != WidgetModePlace.NONE },
        { it.header == WidgetHeader.NAME || it.header == WidgetHeader.NAME_AND_LIMIT },
        ::resets,
        // Below 28 sp the number no longer leads, so the compact layout's larger one is closer to the iPhone.
        { if (it.style == WidgetStyle.FULL && (it.value ?: 0) < 28) WidgetStyle.COMPACT else it.style },
        { minOf(it.value ?: 0, 28) },
        { it.showCache },
        { it.body },
        { it.value ?: 0 },
    )) ?: limits.first().let { only ->
        // Too short for a header and a number: one line with the limit and its value.
        val words = textWidth(only.label, 12, false) + 8 + textWidth(only.percent, 12, true) + 4 + textWidth(mode, 12, false) + 3 <= headerWidth
        WidgetPlan(WidgetStyle.LIST, WidgetHeader.NONE, null, 12, 12, null, 1, listOf(false),
            if (words) WidgetModePlace.ROWS else WidgetModePlace.NONE, false, 0f)
    }
}
