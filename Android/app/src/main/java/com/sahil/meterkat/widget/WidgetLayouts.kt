package com.sahil.meterkat.widget

import com.sahil.meterkat.domain.ChartSummary
import com.sahil.meterkat.domain.accountTitle
import com.sahil.meterkat.domain.shortAccount
import com.sahil.meterkat.domain.spokenName
import com.sahil.meterkat.model.ProviderUsage
import com.sahil.meterkat.model.UsageWindow
import com.sahil.meterkat.model.instant
import java.time.Duration
import java.time.Instant

// The iPhone's Home Screen widgets, from `Shared/WidgetLayouts.swift`: small, medium, large and extra
// large. Every number here is that file's, so change both together. Coordinates are dp inside the padding.

/** What the widgets draw. [providers] are the ones turned on, in the user's order. */
internal data class WidgetData(
    val providers: List<ProviderUsage>,
    val now: Instant,
    val remaining: Boolean,
    /** When a provider was read, and whether that reading is old. */
    val reading: (ProviderUsage) -> WidgetReading,
    /** "Updated 10:41 · mac-mini". */
    val updated: String?,
) {
    val mode = if (remaining) "left" else "used"

    fun value(window: UsageWindow) = widgetValue(window, remaining, now)

    fun cacheAge(provider: ProviderUsage) =
        reading(provider).takeIf { it.old && provider.windows.isNotEmpty() }?.let { widgetCacheAge(it.time, now) }

    fun cacheLine(providers: List<ProviderUsage>) = widgetCacheLine(providers.filter { it.windows.isNotEmpty() }.map(reading), now)

    fun rows(windows: List<UsageWindow>, count: Int) = widgetRows(windows, count) { widgetUrgent(it, now) }

    fun providerRows(providers: List<ProviderUsage>, count: Int) =
        widgetRows(providers, count) { provider -> provider.windows.any { widgetUrgent(it, now) } }

    fun spoken(window: UsageWindow, providerId: String?) =
        ChartSummary.spoken(null, widgetWindowName(window, providerId),
            window.reportedPercent(now).let { if (remaining) 100 - it else it }, remaining,
            instant(window.resetsAt)?.let { Duration.between(now, it).seconds }, null)
}

/** The iPhone widget to draw. Its content is as large as on iPhones; what an Android widget has more or less is padding. */
internal enum class Family(val widths: ClosedFloatingPointRange<Float>, val heights: ClosedFloatingPointRange<Float>) {
    SMALL(109f..138f, 109f..138f),
    MEDIUM(260f..332f, 109f..138f),
    LARGE(260f..332f, 279f..350f),
    EXTRA_LARGE(260f..332f, 480f..620f),
    /** The Lock Screen's rectangular widget, for a widget smaller than any on the iPhone's Home Screen. */
    RECTANGULAR(0f..138f, 0f..86f);

    fun fits(width: Float, height: Float) = width >= widths.start && height >= heights.start
}

internal const val WIDGET_PADDING = 16f
/** The padding of a widget that is smaller than the iPhone's. */
internal const val LEAST_PADDING = 8f

/** The first of [families] that fits a widget of [width] by [height] dp, and the size of its content. */
internal fun widgetFamily(width: Float, height: Float, families: List<Family>): Triple<Family, Float, Float> {
    val roomX = width - 2 * LEAST_PADDING
    val roomY = height - 2 * LEAST_PADDING
    val family = families.firstOrNull { it.fits(roomX, roomY) } ?: Family.RECTANGULAR
    fun content(full: Float, room: Float, range: ClosedFloatingPointRange<Float>) =
        (full - 2 * WIDGET_PADDING).coerceAtLeast(minOf(range.start, room)).coerceAtMost(range.endInclusive)
    return if (family == Family.RECTANGULAR) Triple(family, minOf(roomX, 306f).coerceAtLeast(1f), roomY.coerceIn(1f, 86f))
        else Triple(family, content(width, roomX, family.widths), content(height, roomY, family.heights))
}

private const val VALUE_COLUMN = 38f

// MARK: Building blocks

private fun Sheet.more(count: Int) = if (count > 0) "+$count" else ""

/**
 * Provider logo and name, with the leading provider's dot and "+2" at the end, and the limit's name below,
 * after the account's when the provider has several.
 */
private fun Sheet.title(provider: ProviderUsage, windowName: String?, shortWindow: String?, top: Float, width: Float,
    dot: Boolean = false, hidden: Int = 0) {
    marks += Mark.Logo(provider.id, 0f, top + (line(Type.LABEL) - 14) / 2, 14f)
    val badge = more(hidden)
    val badgeWidth = if (badge.isEmpty()) 0f else 5 + width(badge, Type.META)
    val end = fitted(provider.name, Type.LABEL, Tone.INK, 19f, top, width - 19 - (if (dot) 12 else 0) - 7 - badgeWidth, 0.8f)
    if (dot) marks += Mark.Dot(end + 5, top + (line(Type.LABEL) - 7) / 2)
    if (badge.isNotEmpty()) textEnd(badge, Type.META, Tone.SECONDARY, width, top + (line(Type.LABEL) - line(Type.META)) / 2)
    val y = top + line(Type.LABEL) + 1
    val account = provider.shortAccount(14)
    if (account == null) {
        if (windowName != null) fitted(windowName, Type.META, Tone.SECONDARY, 0f, y, width, 0.8f)
        return
    }
    val lines = listOf(account to windowName, account to shortWindow, (provider.shortAccount(8) ?: account) to shortWindow)
    fun after(name: String?) = name?.let { " · $it" }.orEmpty()
    val (name, limit) = lines.firstOrNull { width(it.first, Type.META) + width(after(it.second), Type.META) <= width } ?: lines.last()
    val x = fitted(name, Type.META, Tone.INK, 0f, y, width - width(after(limit), Type.META), 0.8f)
    if (limit != null) text(after(limit), Type.META, Tone.SECONDARY, x, y)
}

private fun Sheet.titleHeight() = line(Type.LABEL) + 1 + line(Type.META)

/** The large value with a small "used" or "left" on its baseline, in [room] dp. */
private fun Sheet.number(value: String, suffix: String?, type: Type, top: Float, room: Float) {
    val word = if (suffix == null) 0f else 4 + width(suffix, Type.META)
    val scale = ((room - word) / width(value, type)).coerceIn(0.5f, 1f)
    val end = text(value, type, Tone.INK, 0f, top + size(type) * (1 - scale) * ASCENT, scale)
    if (suffix != null) text(suffix, Type.META, Tone.SECONDARY, end + 4, top + (size(type) - size(Type.META)) * ASCENT)
}

private fun Sheet.leadHeight(type: Type, cached: Boolean) =
    titleHeight() + 4 + line(type) + line(Type.META) * if (cached) 2 else 1

/** Name and limit at the top, value and reset at the bottom of [height] dp. [cache] is the age of an old reading. */
private fun Sheet.lead(data: WidgetData, provider: ProviderUsage, window: UsageWindow, type: Type, width: Float, height: Float,
    cache: String? = null, dot: Boolean = false, hidden: Int = 0) {
    title(provider, widgetWindowName(window, provider.id), widgetShortLabel(window), 0f, width, dot, hidden)
    var y = height - line(type) - line(Type.META) * if (cache != null) 2 else 1
    number(data.value(window), data.mode, type, y, width)
    y += line(type)
    fitted(widgetReset(window, data.now), Type.META, Tone.SECONDARY, 0f, y, width, 0.8f)
    if (cache != null) fitted(cache, Type.META, Tone.SECONDARY, 0f, y + line(Type.META), width, 0.8f)
    say(0f, listOfNotNull("${provider.spokenName()}, ${data.spoken(window, provider.id)}", data.cacheAge(provider),
        if (hidden > 0) "$hidden more" else null).joinToString())
}

/** What the lead block becomes when a provider has no limit to show. */
internal fun Sheet.unavailable(provider: ProviderUsage, windowName: String?, value: String, reason: String, shortWindow: String? = null) {
    title(provider, windowName, shortWindow, 0f, width)
    val y = height - line(Type.NUMBER) - line(Type.META)
    number(value, null, Type.NUMBER, y, width)
    fitted(reason, Type.META, Tone.SECONDARY, 0f, y + line(Type.NUMBER), width, 0.8f)
    say(0f, listOfNotNull(provider.spokenName(), windowName, reason).joinToString())
}

/** "42%" at the end of a row, in a column that keeps the values in line. */
private fun Sheet.rowValue(value: String, type: Type, end: Float, top: Float): Float {
    textEnd(value, type, Tone.INK, end, top)
    return end - maxOf(width(value, type), VALUE_COLUMN)
}

/** "Week    3d 4h   18%". The countdown goes first when the row is too narrow. */
private fun Sheet.windowRow(data: WidgetData, window: UsageWindow, x: Float, top: Float, width: Float, column: Int = 0) {
    val label = widgetShortLabel(window)
    val meta = top + (size(Type.LABEL) - size(Type.META)) * ASCENT
    val value = rowValue(data.value(window), Type.LABEL, x + width, top)
    val countdown = widgetCountdown(window, data.now)
    val room = value - 6 - x
    val shows = window.resetsAt != null && width(label, Type.META) + 16 + width(countdown, Type.META) <= room
    if (shows) textEnd(countdown, Type.META, Tone.SECONDARY, value - 6, meta)
    fitted(label, Type.META, Tone.SECONDARY, x, meta, if (shows) room else room - 10)
    say(top, data.spoken(window, null), column)
}

/** "Claude    5h   42%": one provider with its limit, or why it has none. */
private fun Sheet.providerRow(data: WidgetData, provider: ProviderUsage, x: Float, top: Float, width: Float, column: Int = 0) {
    val window = widgetFace(provider, data.now)
    val height = if (window == null) line(Type.META) else line(Type.LABEL)
    val shortName = widgetRowName(provider, 11)
    val spokenName = provider.spokenName(widgetShortName(provider))
    val meta = top + (height - line(Type.META)) / 2
    marks += Mark.Logo(provider.id, x, top + (height - 12) / 2, 12f)
    if (window == null) {
        val name = fitted(shortName, Type.META, Tone.INK, x + 17, meta, width - 17, 0.8f)
        val room = x + width - name - 12
        val reason = widgetUnavailable(provider)
        if (width(reason, Type.META) <= room) textEnd(reason, Type.META, Tone.SECONDARY, x + width, meta)
        else fitted(reason, Type.META, Tone.SECONDARY, name + 12, meta, room)
        return say(top, "$spokenName, $reason", column)
    }
    val value = rowValue(data.value(window), Type.LABEL, x + width, top)
    val tiny = widgetTinyLabel(window)
    textEnd(tiny, Type.META, Tone.SECONDARY, value - 5, meta)
    // Narrower than any iPhone's, the list shrinks a name further rather than cut it.
    val least = if (column == 1 && this.width < LEAST_MEDIUM) 0.65f else 0.8f
    fitted(shortName, Type.META, Tone.INK, x + 17, meta, value - 5 - width(tiny, Type.META) - 12 - x - 17, least)
    say(top, "$spokenName, ${data.spoken(window, provider.id)}", column)
}

/** Text over several lines. */
internal fun Sheet.message(text: String, tone: Tone = Tone.SECONDARY, link: Boolean = false) {
    var y = 0f
    if (link) {
        marks += Mark.Link(0f, 0f, size(Type.BODY) + 3)
        y = size(Type.BODY) + 9
    }
    var rest = text.split(' ')
    while (rest.isNotEmpty() && (y == 0f || y + line(Type.BODY) <= height + 1)) {
        var count = rest.indices.last { it == 0 || width(rest.take(it + 1).joinToString(" "), Type.BODY) <= width } + 1
        // The last line that fits takes what is left, cut.
        if (y + 2 * line(Type.BODY) > height + 1) count = rest.size
        fitted(rest.take(count).joinToString(" "), Type.BODY, tone, 0f, y, width)
        rest = rest.drop(count)
        y += line(Type.BODY)
    }
    say(0f, text)
}

// MARK: Small

/** One limit alone. `SingleLimitWidgetLayout`. */
internal fun Sheet.usageLimit(data: WidgetData, provider: ProviderUsage, window: UsageWindow) =
    lead(data, provider, window, Type.NUMBER, width, height, data.cacheAge(provider))

/** A provider's leading limit with up to three others under it. `ProviderLimitsWidgetLayout`. */
internal fun Sheet.providerLimits(data: WidgetData, provider: ProviderUsage) {
    val headline = widgetHeadline(provider) ?: return
    val others = widgetWindows(provider) - headline
    val space = height - leadHeight(Type.NUMBER, data.cacheAge(provider) != null)
    val count = smallRows(space, others.size)
    // Without a row to put it in, a limit about to run out leads.
    val lead = if (count == 0) widgetFace(provider, data.now) ?: headline else headline
    val rows = data.rows(others, count)
    leadAndRows(data, provider, lead, others.size - rows.size, rows.size) { index, top -> windowRow(data, rows[index], 0f, top, width) }
}

/** The small widget with other providers instead of other limits, for an Overview or All Limits widget too narrow for its own layout. */
internal fun Sheet.smallOverview(data: WidgetData, providers: List<ProviderUsage>) {
    val (provider, window) = widgetLead(providers, data.now) { widgetFace(it, data.now) } ?: return
    val others = providers - provider
    val count = smallRows(height - leadHeight(Type.NUMBER, data.cacheAge(provider) != null), others.size)
    val rows = data.providerRows(others, count)
    leadAndRows(data, provider, window, others.size - rows.size, rows.size) { index, top -> providerRow(data, rows[index], 0f, top, width) }
}

private fun Sheet.smallRows(space: Float, most: Int): Int =
    ((space - 6 + 2) / (line(Type.LABEL) + 2) + 0.01f).toInt().coerceIn(0, minOf(most, 3))

private fun Sheet.leadAndRows(data: WidgetData, provider: ProviderUsage, window: UsageWindow, hidden: Int, rows: Int, row: (Int, Float) -> Unit) {
    val list = if (rows == 0) 0f else 6 + rows * (line(Type.LABEL) + 2) - 2
    lead(data, provider, window, Type.NUMBER, width, height - list, data.cacheAge(provider), hidden = hidden)
    repeat(rows) { row(it, height - list + 6 + it * (line(Type.LABEL) + 2)) }
}

// MARK: Medium

private const val LEAD_COLUMN = 132f
private const val COLUMN_GAP = 18f
/** The narrowest medium widget on an iPhone (321 pt, less its padding). */
private const val LEAST_MEDIUM = 289f

/** The provider closest to running out, and the others beside it. `OverviewWidgetLayout`. */
internal fun Sheet.overview(data: WidgetData, providers: List<ProviderUsage>) {
    val found = widgetLead(providers, data.now) { widgetFace(it, data.now) }
    if (found == null) {
        providers.take(5).forEachIndexed { index, provider -> providerRow(data, provider, 0f, index * (line(Type.META) + 6), width) }
        return
    }
    val (provider, window) = found
    // Below the iPhone's sizes the leading column gives way, so that the names beside it stay readable.
    val column = LEAD_COLUMN - (LEAST_MEDIUM - width).coerceAtLeast(0f)
    lead(data, provider, window, Type.LEAD_NUMBER, column, height)
    val x = column + COLUMN_GAP
    split = x
    val room = width - x
    val cache = data.cacheLine(providers)
    val footer = 5 + if (cache != null) 5 + line(Type.META) else 0f
    val others = providers - provider
    val step = line(Type.LABEL) + 5
    if (others.isEmpty()) {
        // A lone provider lists its other limits.
        val windows = widgetWindows(provider) - window
        val count = ((height - footer + 5) / step).toInt().coerceIn(0, 5)
        data.rows(windows, count).forEachIndexed { index, row -> windowRow(data, row, x, index * step, room, column = 1) }
    } else {
        val count = (minOf(others.size, 5) downTo 0).first { shown ->
            shown == 0 || shown * step - 5 + (if (shown < others.size) 5 + line(Type.META) else 0f) + footer <= height
        }
        data.providerRows(others, count).forEachIndexed { index, row -> providerRow(data, row, x, index * step, room, column = 1) }
        if (count < others.size) {
            text("+${others.size - count} more", Type.META, Tone.SECONDARY, x, count * step)
            say(count * step, "${others.size - count} more", 1)
        }
    }
    if (cache != null) {
        fitted(cache, Type.META, Tone.SECONDARY, x, height - line(Type.META), room, 0.8f)
        say(height - line(Type.META), cache, 1)
    }
}

// MARK: Large and extra large

private enum class Page { SECTIONS, DENSE, ROOMY_RESETS, RESETS, SUMMARY }

private const val SUMMARY_NAME = 92f
private const val SUMMARY_CELLS = 3
/** Accounts on one line each in the large size, and in the extra-large size without resets. */
private const val SUMMARY_ROWS = 8
private const val TALL_SUMMARY_ROWS = 18

/** The leading limit, then every provider and limit. `AllLimitsWidgetLayout`. */
internal fun Sheet.allLimits(data: WidgetData, providers: List<ProviderUsage>, tall: Boolean) {
    val lead = widgetLead(providers, data.now)
    val label = line(Type.LABEL)
    val meta = line(Type.META)
    fun gap(page: Page) = when (page) {
        Page.SECTIONS -> if (tall) 14f else 8f
        Page.DENSE, Page.RESETS -> 5f
        Page.ROOMY_RESETS -> 14f
        Page.SUMMARY -> 6f
    }
    fun height(page: Page, provider: ProviderUsage): Float = when (page) {
        Page.SECTIONS -> label + if (provider.windows.isEmpty()) 3 + meta else provider.windows.size * (3 + label)
        Page.DENSE -> label + provider.windows.size.coerceAtLeast(1) * (1 + meta)
        else -> if (provider.windows.isEmpty()) meta else label + if (page == Page.SUMMARY) 0f else meta
    }
    val top = if (lead == null) 0f else leadHeight(Type.LEAD_NUMBER, cached = false) + 10
    // Under the list: the spacing around an empty spacer, and the footer.
    val room = height - top - 20 - meta
    fun listed(page: Page) = when {
        page == Page.SECTIONS || page == Page.DENSE || (tall && page != Page.SUMMARY) -> providers.size
        else -> minOf(providers.size, if (tall) TALL_SUMMARY_ROWS else SUMMARY_ROWS)
    }
    fun listHeight(page: Page, shown: List<ProviderUsage>): Float =
        shown.sumOf { height(page, it).toDouble() }.toFloat() + (shown.size - 1).coerceAtLeast(0) * gap(page) +
            if (shown.size < providers.size) gap(page) + meta else 0f
    val pages = Page.entries.filter { it != Page.ROOMY_RESETS || tall }
    var shown = providers
    val page = pages.firstOrNull { page ->
        shown = data.providerRows(providers, listed(page))
        listHeight(page, shown) <= room + 0.01f
    } ?: Page.SUMMARY
    var count = shown.size
    // The iPhone keeps its last choice even when that is a fraction of a point too tall.
    while (count > 0 && listHeight(page, shown) > room + 1) shown = data.providerRows(providers, --count)

    val list = listHeight(page, shown)
    var y = 0f
    if (lead != null) {
        // Spare height goes inside the lead block, or under the list in the extra-large size.
        val block = top - 10 + if (tall) 0f else (room - list).coerceAtLeast(0f)
        lead(data, lead.first, lead.second, Type.LEAD_NUMBER, width, block, dot = true)
        y = block + 10
    }
    for (provider in shown) {
        val leads = provider === lead?.first
        if (page == Page.SECTIONS || page == Page.DENSE) section(data, provider, y, page == Page.DENSE, leads)
        else summaryRow(data, provider, y, page != Page.SUMMARY, leads)
        y += height(page, provider) + gap(page)
    }
    if (shown.size < providers.size) {
        text("+${providers.size - shown.size} more", Type.META, Tone.SECONDARY, 0f, y)
        say(y, "${providers.size - shown.size} more")
    }
    (data.cacheLine(providers) ?: data.updated)?.let {
        fitted(it, Type.META, Tone.SECONDARY, 0f, height - meta, width, 0.8f)
        say(height - meta, it)
    }
}

/** A provider's name and plan, then a line per limit. `ProviderSection`. */
private fun Sheet.section(data: WidgetData, provider: ProviderUsage, top: Float, dense: Boolean, leads: Boolean) {
    val label = line(Type.LABEL)
    val windows = widgetWindows(provider)
    marks += Mark.Logo(provider.id, 0f, top + (label - 13) / 2, 13f)
    val dot = if (leads) 12f else 0f
    val middle = top + (label - line(Type.META)) / 2
    val full = provider.accountTitle
    val short = provider.shortAccount(14)
    val headings = if (full == null || short == null) listOf(null to provider.planLabel)
        else listOf(full to provider.planLabel, short to provider.planLabel, short to null)
    fun after(text: String?) = if (text == null) 0f else 5 + width(text, Type.META)
    val (account, plan) = headings.firstOrNull {
        18 + width(provider.name, Type.LABEL) + after(it.first) + dot + after(it.second) + 9 <= width
    } ?: headings.last()
    var x = fitted(provider.name, Type.LABEL, Tone.INK, 18f, top, width - 18 - dot - 9 - after(account))
    if (account != null) x = text(account, Type.META, Tone.INK, x + 5, middle)
    if (leads) {
        marks += Mark.Dot(x + 5, top + (label - 7) / 2)
        x += 12
    }
    plan?.let { fitted(it, Type.META, Tone.SECONDARY, x + 5, middle, width - x - 14) }
    var y = top + label + if (dense) 1 else 3
    if (windows.isEmpty()) {
        fitted(widgetUnavailable(provider), Type.META, Tone.SECONDARY, 0f, y, width)
        return say(top, "${provider.spokenName()}, ${widgetUnavailable(provider)}")
    }
    say(top, listOfNotNull(provider.spokenName(), provider.planLabel).joinToString())
    for (window in windows) {
        limitRow(data, window, y, dense)
        y += if (dense) line(Type.META) + 1 else label + 3
    }
}

/** "Week        Resets in 3d 4h   18%". `LimitRow`. */
private fun Sheet.limitRow(data: WidgetData, window: UsageWindow, top: Float, dense: Boolean) {
    val type = if (dense) Type.META else Type.LABEL
    val meta = top + (size(type) - size(Type.META)) * ASCENT
    val value = rowValue(data.value(window), type, width, top)
    val short = widgetShortLabel(window)
    val countdown = widgetCountdown(window, data.now)
    fun fits(label: String, reset: String) = width(label, Type.META) + 16 + width(reset, Type.META) <= value - 6
    val reset = when {
        window.resetsAt == null -> null
        !dense && fits(short, widgetReset(window, data.now)) -> widgetReset(window, data.now)
        else -> countdown
    }
    val room = value - 16 - if (reset == null) 0f else width(reset, Type.META) + 6
    if (reset != null) textEnd(reset, Type.META, Tone.SECONDARY, value - 6, meta)
    if (width(short, Type.META) <= room) text(short, Type.META, Tone.SECONDARY, 0f, meta)
    else fitted(widgetTinyLabel(window), Type.META, Tone.SECONDARY, 0f, meta, room, 0.8f)
    say(top, data.spoken(window, null))
}

/** A provider on one line, with up to three limits side by side. `ProviderSummaryRow`. */
private fun Sheet.summaryRow(data: WidgetData, provider: ProviderUsage, top: Float, resets: Boolean, leads: Boolean) {
    val meta = line(Type.META)
    val all = widgetWindows(provider)
    val windows = data.rows(all, SUMMARY_CELLS)
    val badge = more(all.size - windows.size)
    val name = widgetRowName(provider, if (badge.isNotEmpty()) 8 else if (leads) 10 else 11)
    val spokenName = provider.spokenName(widgetShortName(provider))
    marks += Mark.Logo(provider.id, 0f, top + (meta - 12) / 2, 12f)
    val room = SUMMARY_NAME - 16 - (if (leads) 11 else 0) - if (badge.isEmpty()) 0f else 4 + width(badge, Type.META)
    var x = fitted(name, Type.META, Tone.INK, 16f, top, room, 0.75f)
    if (leads) {
        marks += Mark.Dot(x + 4, top + (meta - 7) / 2)
        x += 11
    }
    if (badge.isNotEmpty()) text(badge, Type.META, Tone.SECONDARY, x + 4, top)
    val cells = SUMMARY_NAME + 8
    if (windows.isEmpty()) {
        fitted(widgetUnavailable(provider), Type.META, Tone.SECONDARY, cells, top, width - cells)
        return say(top, "$spokenName, ${widgetUnavailable(provider)}")
    }
    val cell = (width - cells - (SUMMARY_CELLS - 1) * 8) / SUMMARY_CELLS
    windows.forEachIndexed { index, window ->
        val left = cells + index * (cell + 8)
        val value = data.value(window)
        val end = fitted(widgetTinyLabel(window), Type.META, Tone.SECONDARY, left, top + (line(Type.LABEL) - meta) / 2,
            cell - 4 - width(value, Type.LABEL), 0.8f)
        text(value, Type.LABEL, Tone.INK, end + 4, top)
        if (resets) fitted(widgetCountdown(window, data.now), Type.META, Tone.SECONDARY, left, top + line(Type.LABEL), cell)
    }
    say(top, "$spokenName, " + windows.joinToString { data.spoken(it, provider.id) } + if (badge.isEmpty()) "" else ", ${all.size - windows.size} more")
}

// MARK: Rectangular

/**
 * The Lock Screen's rectangular widget: "Claude · 5-hour limit", the value, its reset and the other
 * limits on one line. `AccessoryLimitRectangular`. Lines give way from the bottom in a very short widget.
 */
internal fun Sheet.rectangular(data: WidgetData, provider: ProviderUsage, window: UsageWindow, others: List<Pair<String, UsageWindow>>) {
    val meta = line(Type.META)
    val size = 22 / Type.NUMBER.size
    val number = line(Type.NUMBER) * size
    val room = height + 0.5f
    val withOthers = others.isNotEmpty() && 3 * meta + number <= room
    // An urgent limit without a line of its own leads.
    val hidden = if (withOthers) null else others.map { it.second }.filter { it in provider.windows && widgetUrgent(it, data.now) }
        .maxByOrNull { it.effectivePercent(data.now) }?.takeIf { it.effectivePercent(data.now) > window.effectivePercent(data.now) }
    val shown = hidden ?: window
    val withReset = 2 * meta + number <= room
    val cached = data.cacheAge(provider) != null
    val total = meta + (if (meta + number <= room) number else 0f) + (if (withReset) meta else 0f) + if (withOthers) meta else 0f
    var y = ((height - total) / 2).coerceAtLeast(0f)
    say(0f, listOfNotNull("${provider.spokenName()}, ${data.spoken(shown, provider.id)}", data.cacheAge(provider),
        others.takeIf { it.isNotEmpty() }?.joinToString { "${it.first} ${data.value(it.second)}" }).joinToString())

    marks += Mark.Logo(provider.id, 0f, y + (meta - 12) / 2, 12f)
    if (meta + number > room) {
        val value = rowValue(data.value(shown), Type.META, width, y)
        fitted("${provider.shortAccount(14) ?: provider.name} · ${widgetTinyLabel(shown)}" + if (cached) " · cached" else "", Type.META, Tone.INK, 16f, y, value - 20, 0.7f)
        return
    }
    val names = provider.shortAccount(14)?.let { account ->
        listOf("${provider.name} · $account · ${widgetTinyLabel(shown)}", "$account · ${widgetTinyLabel(shown)}")
    } ?: listOf("${provider.name} · ${widgetWindowName(shown, provider.id)}")
    fitted(names.firstOrNull { width(it, Type.META) <= width - 16 } ?: names.last(), Type.META, Tone.INK, 16f, y, width - 16, 0.7f)
    y += meta
    marks += Mark.Letters(data.value(shown), Type.NUMBER, size(Type.NUMBER) * size, Tone.INK, 0f, y + size(Type.NUMBER) * size * ASCENT)
    val end = width(data.value(shown), Type.NUMBER, size) + 4
    val words = if (cached && !withReset) listOf("${data.mode} · cached", "cached") else listOf(data.mode)
    fitted(words.firstOrNull { width(it, Type.META, 0.8f) <= width - end } ?: words.last(), Type.META, Tone.SECONDARY, end,
        y + (size(Type.NUMBER) * size - size(Type.META)) * ASCENT, width - end, 0.8f)
    y += number
    if (withReset) {
        val reset = widgetReset(shown, data.now)
        val lines = if (!cached) listOf(reset)
            else if (shown.resetsAt == null) listOf(data.cacheAge(provider).orEmpty())
            else listOf("$reset · cached", "${widgetCountdown(shown, data.now)} · cached")
        fitted(lines.firstOrNull { width(it, Type.META, 0.8f) <= width } ?: lines.last(), Type.META, Tone.SECONDARY, 0f, y, width, 0.8f)
        y += meta
    }
    if (withOthers) fitted(others.joinToString(" · ") { "${it.first} ${data.value(it.second)}" }, Type.META, Tone.SECONDARY, 0f, y, width)
}
