package com.sahil.meterkat.widget

import android.content.Context
import android.text.format.DateFormat
import androidx.compose.runtime.Composable
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceModifier
import androidx.glance.Image
import androidx.glance.ImageProvider
import androidx.glance.action.clickable
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxHeight
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.padding
import androidx.glance.layout.size
import androidx.glance.layout.width
import androidx.glance.semantics.contentDescription
import androidx.glance.semantics.semantics
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextAlign
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import com.sahil.meterkat.R
import com.sahil.meterkat.model.ProviderUsage
import com.sahil.meterkat.model.UsageWindow
import com.sahil.meterkat.model.providerNames
import com.sahil.meterkat.model.title
import java.time.Instant
import java.util.Date

internal const val LEAD_WIDTH = 124f
private const val COLUMN_GAP = 16f
private const val MAX_CELLS = 3

/** What the Overview and All Limits widgets draw with; [width] and [height] are inside the padding. */
internal class Board(
    val context: Context,
    val providers: List<ProviderUsage>,
    val lead: Pair<ProviderUsage, UsageWindow>,
    val width: Float,
    val height: Float,
    val now: Instant,
    val remaining: Boolean,
    /** What to say about old readings, longest first; empty when all are fresh. */
    val cacheLines: List<String>,
    val updated: Instant?,
    val ink: ColorProvider,
    val sub: ColorProvider,
    val dp: (Float) -> Float,
    val textWidth: (String, Int, Boolean) -> Float,
) {
    val mode = if (remaining) "left" else "used"

    /** The column that values end in, wide enough for "100%" at any text size and [smaller] sp below it. */
    fun valueWidth(smaller: Int = 0) = if (smaller == 0) maxOf(40f, textWidth("100%", 14, true) + 4) else textWidth("100%", 14 - smaller, true) + 3

    fun value(window: UsageWindow) = displayPercent(window, remaining, now)

    fun line(sp: Int) = widgetLine(sp, dp)

    fun quiet(align: TextAlign = TextAlign.Start) = TextStyle(color = sub, fontSize = 12.sp, textAlign = align)

    fun strong(sp: Int = 14, align: TextAlign = TextAlign.Start) =
        TextStyle(color = ink, fontSize = sp.sp, fontWeight = FontWeight.Medium, textAlign = align)

    fun open(provider: ProviderUsage) =
        actionStartActivity(destination(context, provider.identityKey, widgetHeadline(provider)?.id))

    fun pickProviders(items: List<ProviderUsage>, shown: Int) =
        widgetPick(items.map { p -> p.windows.maxOfOrNull { it.effectivePercent(now) } ?: 0.0 }, shown).map(items::get)

    fun pick(windows: List<UsageWindow>, shown: Int) =
        widgetPick(windows.map { it.effectivePercent(now) }, shown).map(windows::get)

    /** The first of [texts] that fits [width] dp, or the last. */
    fun fitting(texts: List<String>, width: Float) = texts.firstOrNull { textWidth(it, 12, false) + 3 <= width } ?: texts.lastOrNull().orEmpty()

    /** The provider's own name ("OpenCode Go"), or the short one where that is cut. */
    fun name(provider: ProviderUsage, width: Float) =
        if (textWidth(provider.name, 14, true) + 3 <= width) provider.name else widgetShortName(provider)

    fun spoken(provider: ProviderUsage, windows: List<UsageWindow>) =
        if (windows.isEmpty()) "${provider.name}, ${widgetUnavailable(provider)}"
        else "${provider.name}, " + windows.joinToString {
            "${widgetLeadLabel(it)} ${value(it)} $mode" + if (it.resetsAt == null) "" else ", ${resetLabel(it, now)}"
        }
}

/** "ChatGPT", "OpenCode", "Copilot": what one-line rows call a provider. Mirrors `ProviderID.displayName` in Shared. */
internal fun widgetShortName(provider: ProviderUsage) = providerNames[provider.id] ?: provider.name

/** The leading limit on the left and every other provider on the right. Mirrors `OverviewWidgetLayout` in Shared. */
@Composable
internal fun OverviewBoard(board: Board) {
    val (provider, window) = board.lead
    val others = board.providers.filter { it.identityKey != provider.identityKey }
    val right = board.width - LEAD_WIDTH - COLUMN_GAP
    Row(GlanceModifier.fillMaxSize()) {
        Column(GlanceModifier.width(LEAD_WIDTH.dp).fillMaxHeight()) {
            val rest = if (others.isEmpty()) emptyList() else widgetWindows(provider) - window
            LeadBlock(board, LEAD_WIDTH, board.height, rest, stretch = true)
        }
        Column(GlanceModifier.padding(start = COLUMN_GAP.dp).fillMaxSize()) {
            val footer = if (board.cacheLines.isNotEmpty()) board.line(12) + 2 else 0f
            Column(GlanceModifier.fillMaxWidth().defaultWeight()) {
                if (others.isEmpty()) {
                    val rest = widgetWindows(provider) - window
                    val room = ((board.height - footer) / (board.line(14) + 4)).toInt().coerceIn(1, 9)
                    val rows = board.pick(rest, if (rest.size <= room) rest.size else room - 1)
                    rows.forEach { LimitLine(board, provider, it, dense = false, board.fullResets(rows, right), right, top = 4f) }
                    if (rows.size < rest.size) Text("\u200E+${rest.size - rows.size} more", GlanceModifier.padding(top = 4.dp), style = board.quiet(), maxLines = 1)
                } else
                    ProviderBoard(board, others, right, board.height - footer,
                        BoardStyle.entries, maxCells = 1, leading = null)
            }
            board.cacheLines.firstOrNull()?.let { line ->
                Text(board.fitting(board.cacheLines, right), GlanceModifier.fillMaxWidth().semantics { contentDescription = line },
                    style = board.quiet(), maxLines = 1)
            }
        }
    }
}

private fun leadHeight(board: Board) = board.line(14) + board.line(12) * 2 + board.line(if (board.height >= 220) 36 else 28)

private fun footerHeight(board: Board) = board.line(12) + 4

/** False on a short widget where the large number would hide providers: the list goes first there. */
internal fun allLimitsHasLead(board: Board): Boolean {
    fun shown(height: Float) =
        boardPlan(height - footerHeight(board), board.providers.map { it.windows.size }, BoardStyle.entries, board.dp).shown
    val below = shown(board.height - leadHeight(board) - 10)
    return below == board.providers.size || below >= 3 && below >= shown(board.height) - 3
}

/** The leading limit on top, then every provider with its limits. Mirrors `AllLimitsWidgetLayout` in Shared. */
@Composable
internal fun AllLimitsBoard(board: Board) {
    val leadHeight = leadHeight(board)
    val footer = footerHeight(board)
    val withLead = allLimitsHasLead(board)
    Column(GlanceModifier.fillMaxSize()) {
        if (withLead) LeadBlock(board, board.width, leadHeight, emptyList(), stretch = false)
        Column(GlanceModifier.fillMaxWidth().defaultWeight().padding(top = if (withLead) 10.dp else 0.dp)) {
            ProviderBoard(board, board.providers, board.width, board.height - footer - if (withLead) leadHeight + 10 else 0f,
                BoardStyle.entries, MAX_CELLS, leading = board.lead.first.identityKey)
        }
        val time = board.updated?.let { DateFormat.getTimeFormat(board.context).format(Date.from(it)) }
        val lines = board.cacheLines.ifEmpty { listOfNotNull(time?.let { "Updated $it" }, time) }
        // Without the large number, "Used" or "Left" is said here.
        val texts = if (withLead) lines else lines.map { "${board.mode.replaceFirstChar(Char::uppercase)} · $it" }
        Text(board.fitting(texts, board.width - 24), GlanceModifier.fillMaxWidth().padding(top = 4.dp, end = 24.dp)
            .semantics { contentDescription = texts.firstOrNull().orEmpty() }, style = board.quiet(), maxLines = 1)
    }
}

/** Name, limit, the large value and its reset, with as many of [rest] below as [height] dp allows. */
@Composable
private fun LeadBlock(board: Board, width: Float, height: Float, rest: List<UsageWindow>, stretch: Boolean) {
    val (provider, window) = board.lead
    val percent = board.value(window)
    // Very large text in a short widget leaves no room for every line. The reset goes first, then the limit's name.
    val small = ((height - board.line(14) - board.line(24)) / board.line(12)).toInt().coerceIn(0, 2)
    val base = board.line(14) + board.line(12) * small
    val word = 4 + board.textWidth(board.mode, 12, false) + if (small == 0 && rest.isNotEmpty()) 4 + board.textWidth("+${rest.size}", 12, false) else 0f
    val size = listOf(44, 36, 28).firstOrNull {
        base + board.line(it) <= height && board.textWidth(percent, it, true) + word <= width
    } ?: 24
    // The rows give way to a value that leads.
    val rowSize = if (size > 36 && base + board.line(36) + rest.size * (board.line(12) + 2) + 4 <= height) 36 else size
    val spare = height - base - board.line(rowSize) - 4
    val rows = board.pick(rest, (spare / (board.line(12) + 2)).toInt().coerceIn(0, 6))
    val hidden = rest.size - rows.size
    val reset = resetLabel(window, board.now).takeIf { board.textWidth(it, 12, false) + 3 <= width }
        ?: widgetCountdown(window, board.now).orEmpty()
    Column(GlanceModifier.fillMaxWidth().then(if (stretch) GlanceModifier.fillMaxHeight() else GlanceModifier)
        .clickable(actionStartActivity(destination(board.context, provider.identityKey, window.id)))
        .semantics {
            contentDescription = "${provider.name}, ${widgetLeadLabel(window)}, $percent ${board.mode}, " +
                resetLabel(window, board.now) + if (hidden > 0) ", $hidden more" else ""
        }) {
        Row(GlanceModifier.fillMaxWidth().padding(end = 24.dp), verticalAlignment = Alignment.CenterVertically) {
            WidgetProviderLogo(provider.id)
            Text(board.name(provider, width - 16 - 24 - if (stretch) 0 else 12), style = board.strong(), maxLines = 1)
            if (!stretch) LeadDot()
        }
        if (small > 0) Row {
            val badge = if (hidden > 0) "\u200E+$hidden" else ""
            val label = widgetLeadLabel(window)
            val fits = board.textWidth(label, 12, false) + 7 + board.textWidth(badge, 12, false) <= width
            Text(label, if (fits) GlanceModifier else GlanceModifier.defaultWeight(), style = board.quiet(), maxLines = 1)
            if (hidden > 0) Text(badge, GlanceModifier.padding(start = 4.dp), style = board.quiet(), maxLines = 1)
        }
        if (stretch) Spacer(GlanceModifier.defaultWeight())
        Row(verticalAlignment = Alignment.Bottom) {
            Text(percent, style = TextStyle(color = board.ink, fontSize = (if (rows.isEmpty()) size else rowSize).sp,
                fontWeight = FontWeight.Bold, fontFamily = NumberFamily), maxLines = 1)
            Text(board.mode, GlanceModifier.padding(start = 4.dp), style = board.quiet(), maxLines = 1)
            // The badge's own line gave way.
            if (small == 0 && hidden > 0) Text("\u200E+$hidden", GlanceModifier.padding(start = 4.dp), style = board.quiet(), maxLines = 1)
        }
        if (small > 1) Text(reset, style = board.quiet(), maxLines = 1)
        if (rows.isNotEmpty()) Column(GlanceModifier.fillMaxWidth().padding(top = 2.dp)) {
            rows.forEach { LimitLine(board, provider, it, dense = true, full = false, width, top = 2f) }
        }
    }
}

@Composable
private fun LeadDot() {
    Box(GlanceModifier.padding(start = 5.dp)) {
        Image(ImageProvider(R.drawable.ic_widget_dot), null, GlanceModifier.size(7.dp))
    }
}

@Composable
private fun ProviderBoard(
    board: Board,
    providers: List<ProviderUsage>,
    width: Float,
    height: Float,
    styles: List<BoardStyle>,
    maxCells: Int,
    leading: String?,
) {
    val plan = boardPlan(height, providers.map { it.windows.size }, styles, board.dp)
    val shown = board.pickProviders(providers, plan.shown)
    val summary = plan.style == BoardStyle.SUMMARY || plan.style == BoardStyle.SUMMARY_RESETS
    val cells = if (summary) SummaryCells.fit(board, shown, width, maxCells, plan.style == BoardStyle.SUMMARY_RESETS) else null
    val full = plan.style == BoardStyle.SECTIONS && board.fullResets(shown.flatMap { it.windows }, width)
    // Glance draws at most ten children per container.
    shown.withIndex().chunked(10).forEach { chunk ->
        Column(GlanceModifier.fillMaxWidth()) {
            chunk.forEach { (index, provider) ->
                val modifier = GlanceModifier.fillMaxWidth().padding(top = (if (index == 0) 0f else plan.gap).dp)
                val isLead = provider.identityKey == leading
                if (cells != null) SummaryRow(board, provider, cells, isLead, width, modifier)
                else ProviderSection(board, provider, width, plan.style == BoardStyle.DENSE, full, isLead, modifier)
            }
        }
    }
    val hidden = providers.size - plan.shown
    if (hidden > 0)
        Text("\u200E+$hidden more", GlanceModifier.clickable(actionStartActivity(destination(board.context)))
            .semantics { contentDescription = if (hidden == 1) "1 more provider" else "$hidden more providers" },
            style = board.quiet(), maxLines = 1)
}

/** A provider's name and plan, then a line per limit. */
@Composable
private fun ProviderSection(board: Board, provider: ProviderUsage, width: Float, dense: Boolean, full: Boolean, isLead: Boolean, modifier: GlanceModifier) {
    val windows = widgetWindows(provider)
    Column(modifier) {
        Row(GlanceModifier.fillMaxWidth().clickable(board.open(provider)), verticalAlignment = Alignment.CenterVertically) {
            WidgetProviderLogo(provider.id)
            Text(board.name(provider, width - 16 - if (isLead) 12 else 0), style = board.strong(), maxLines = 1)
            if (isLead) LeadDot()
            provider.planLabel?.takeIf {
                !provider.name.contains(it, ignoreCase = true) &&
                    16 + board.textWidth(provider.name, 14, true) + 17 + board.textWidth(it, 12, false) <= width
            }?.let { Text(it, GlanceModifier.padding(start = 5.dp), style = board.quiet(), maxLines = 1) }
        }
        if (windows.isEmpty()) Text(widgetUnavailable(provider), style = board.quiet(), maxLines = 1)
        windows.chunked(10).forEach { chunk ->
            Column(GlanceModifier.fillMaxWidth()) {
                chunk.forEach { LimitLine(board, provider, it, dense, full, width, top = if (dense) 0f else 2f) }
            }
        }
    }
}

/** Whether [text] fits between a limit's name and its value on a line [width] dp wide. */
private fun Board.fitsLine(window: UsageWindow, text: String, width: Float) =
    minOf(textWidth(widgetShortLabel(window), 12, false), 80f) + 6 + textWidth(text, 12, false) + 8 + valueWidth() + 3 <= width

/** Whether every one of [windows] has room for "Resets in 2d 18h", so that all lines read the same. */
private fun Board.fullResets(windows: List<UsageWindow>, width: Float) =
    windows.all { it.resetsAt == null || fitsLine(it, resetLabel(it, now), width) }

/** "Week   Resets in 2d 18h   40%", with only "2d 18h" unless [full], or no reset where the line is too narrow. */
@Composable
private fun LimitLine(board: Board, provider: ProviderUsage, window: UsageWindow, dense: Boolean, full: Boolean, width: Float, top: Float) {
    val percent = board.value(window)
    val value = if (dense) 12 else 14
    val countdown = widgetCountdown(window, board.now)
    val reset = (if (full && countdown != null) resetLabel(window, board.now) else countdown)?.takeIf { board.fitsLine(window, it, width) }
    Row(GlanceModifier.fillMaxWidth().padding(top = top.dp)
        .clickable(actionStartActivity(destination(board.context, provider.identityKey, window.id)))
        .semantics {
            contentDescription = "${window.title}, $percent ${board.mode}" + (countdown?.let { ", ${resetLabel(window, board.now)}" } ?: "")
        }, verticalAlignment = Alignment.Bottom) {
        Text(widgetShortLabel(window), GlanceModifier.defaultWeight(), style = board.quiet(), maxLines = 1)
        if (reset != null) Text(reset, GlanceModifier.padding(start = 6.dp), style = board.quiet(), maxLines = 1)
        Box(GlanceModifier.width(board.valueWidth().dp), contentAlignment = Alignment.BottomEnd) {
            Text(percent, style = board.strong(value, TextAlign.End), maxLines = 1)
        }
    }
}

/** The columns of a one-line-per-provider list: how wide the names are and how many limits fit beside them. */
internal data class SummaryCells(val name: Float, val dot: Boolean, val count: Int, val resets: Boolean, val countdowns: Boolean,
    /** Whether "+2" goes beside the names. It is left out of every row when it would squeeze one. */
    val badges: Boolean,
    /** How many sp below normal one-limit rows are, so that names aren't cut in a narrow widget. */
    val smaller: Int = 0) {
    companion object {
        fun fit(board: Board, providers: List<ProviderUsage>, width: Float, max: Int, resets: Boolean): SummaryCells {
            fun text(text: String) = board.textWidth(text, 12, false)
            for (count in max downTo 2) {
                val name = providers.maxOfOrNull {
                    16 + text(widgetShortName(it)) + (if (it.windows.size > count) 4 + text("+${it.windows.size - count}") else 0f) + 19
                } ?: 0f
                val cell = providers.flatMap { shown(it, count, board.now) }.maxOfOrNull {
                    maxOf(text(widgetTinyLabel(it)) + 4 + board.textWidth(board.value(it), 14, true),
                        if (resets) text(widgetCountdown(it, board.now).orEmpty()) else 0f) + 8
                } ?: 0f
                if (minOf(name, 104f) + count * cell > width) continue
                val column = minOf(name, width - count * cell).coerceAtLeast(40f)
                val badges = providers.all {
                    val hidden = it.windows.size - count
                    hidden <= 0 || minOf(text(widgetShortName(it)), text("OpenCode")) + 16 + 4 + text("+$hidden") + 6 <= column
                }
                return SummaryCells(column, column >= name, count, resets, countdowns = false, badges = badges)
            }
            return single(board, providers, width, resets)
        }

        /** Rows with one limit each: the name takes what the limit leaves, and gets smaller before it is cut. */
        private fun single(board: Board, providers: List<ProviderUsage>, width: Float, resets: Boolean): SummaryCells {
            val listed = providers.filter { it.windows.isNotEmpty() }
            fun spare(provider: ProviderUsage, smaller: Int) = singleSpare(board, provider, width, smaller)
            fun badge(provider: ProviderUsage) =
                if (resets || provider.windows.size < 2) 0f else 4 + board.textWidth("+${provider.windows.size - 1}", 12, false)
            // Never below 11 dp, which is about the smallest text in the widgets at the normal text size.
            val sizes = (0..3).filter { it == 0 || board.dp((12 - it).toFloat()) >= 11 }
            val smaller = sizes.firstOrNull { size -> listed.all { spare(it, size) >= 0 } } ?: sizes.last()
            val badges = listed.all { badge(it) == 0f || spare(it, smaller) >= badge(it) }
            fun rest(provider: ProviderUsage) = spare(provider, smaller) - if (badges) badge(provider) else 0f
            val dot = listed.all { rest(it) >= 12 }
            val countdowns = !resets && listed.all {
                val countdown = widgetCountdown(shown(it, 1, board.now).first(), board.now)
                rest(it) >= 12 + if (countdown == null) 0f else board.textWidth(countdown, 12, false) + 6
            }
            return SummaryCells(width, dot, 1, resets, countdowns, badges, smaller)
        }

        /** What a one-limit row [width] dp wide has left beside its name; negative when the name is cut. */
        fun singleSpare(board: Board, provider: ProviderUsage, width: Float, smaller: Int): Float {
            val label = shown(provider, 1, board.now).firstOrNull()?.let(::widgetTinyLabel).orEmpty()
            return width - 16 - board.textWidth(widgetShortName(provider), 12 - smaller, false) - 5 -
                board.textWidth(label, 12 - smaller, false) - board.valueWidth(smaller)
        }

        /** A provider's first [count] limits, with the highest at 90% or more brought in. */
        fun shown(provider: ProviderUsage, count: Int, now: Instant): List<UsageWindow> {
            val headline = widgetHeadline(provider) ?: return emptyList()
            val windows = listOf(headline) + (widgetWindows(provider) - headline)
            return widgetPick(windows.map { it.effectivePercent(now) }, count).map(windows::get)
        }
    }
}

@Composable
private fun SummaryRow(board: Board, provider: ProviderUsage, cells: SummaryCells, isLead: Boolean, width: Float, modifier: GlanceModifier) {
    val windows = SummaryCells.shown(provider, cells.count, board.now)
    val hidden = provider.windows.size - windows.size
    if (cells.count == 1 && cells.resets) return NamedRow(board, provider, windows, isLead && cells.dot, cells.smaller, width, modifier)
    Row(modifier.clickable(board.open(provider)).semantics {
        contentDescription = board.spoken(provider, windows) + if (hidden > 0) ", $hidden more" else ""
    }, verticalAlignment = if (cells.resets) Alignment.Top else Alignment.CenterVertically) {
        val single = cells.count == 1
        // Without a limit, the reason takes what the name leaves: a long one mustn't push the name out.
        val nameWidth = if (!single) GlanceModifier.width(cells.name.dp) else if (windows.isEmpty()) GlanceModifier else GlanceModifier.defaultWeight()
        Row(nameWidth.padding(end = (if (single) 4 else 6).dp), verticalAlignment = Alignment.CenterVertically) {
            WidgetProviderLogo(provider.id)
            val name = widgetShortName(provider)
            val badge = if (hidden > 0 && cells.badges) 4 + board.textWidth("+$hidden", 12, false) else 0f
            val fits = if (single) windows.isEmpty() || SummaryCells.singleSpare(board, provider, width, cells.smaller) >= badge
                else 16 + board.textWidth(name, 12, false) + badge + 6 <= cells.name
            // A long name gives way to the count beside it.
            Text(name, if (fits) GlanceModifier else GlanceModifier.defaultWeight(),
                style = TextStyle(color = board.ink, fontSize = (12 - cells.smaller).sp), maxLines = 1)
            if (isLead && cells.dot) LeadDot()
            if (hidden > 0 && cells.badges) Text("\u200E+$hidden", GlanceModifier.padding(start = 4.dp), style = board.quiet(), maxLines = 1)
        }
        if (windows.isEmpty()) {
            Text(widgetUnavailable(provider), GlanceModifier.defaultWeight(),
                style = board.quiet(if (single) TextAlign.End else TextAlign.Start), maxLines = 1)
        } else if (single) {
            val window = windows.first()
            if (cells.countdowns) widgetCountdown(window, board.now)?.let {
                Text(it, GlanceModifier.padding(end = 6.dp), style = board.quiet(), maxLines = 1)
            }
            RowValue(board, window, cells.smaller)
        } else {
            // Empty cells keep the columns lined up from row to row.
            for (index in 0 until cells.count) Column(GlanceModifier.defaultWeight()) {
                windows.getOrNull(index)?.let { window ->
                    Row(verticalAlignment = Alignment.Bottom) {
                        Text(widgetTinyLabel(window), GlanceModifier.padding(end = 4.dp), style = board.quiet(), maxLines = 1)
                        Text(board.value(window), style = board.strong(), maxLines = 1)
                    }
                    if (cells.resets) Text(widgetCountdown(window, board.now).orEmpty(), style = board.quiet(), maxLines = 1)
                }
            }
        }
    }
}

/** "5h   25%" at the end of a one-limit row. */
@Composable
private fun RowValue(board: Board, window: UsageWindow, smaller: Int) {
    Row(verticalAlignment = Alignment.Bottom) {
        Text(widgetTinyLabel(window), style = TextStyle(color = board.sub, fontSize = (12 - smaller).sp), maxLines = 1)
        Box(GlanceModifier.width(board.valueWidth(smaller).dp), contentAlignment = Alignment.BottomEnd) {
            Text(board.value(window), style = board.strong(14 - smaller, TextAlign.End), maxLines = 1)
        }
    }
}

/** A provider's first limit beside its name and the others under it: "Wk 40% · Fable 13%". */
@Composable
private fun NamedRow(board: Board, provider: ProviderUsage, windows: List<UsageWindow>, dot: Boolean, smaller: Int, width: Float, modifier: GlanceModifier) {
    val others = widgetWindows(provider) - windows.toSet()
    Column(modifier.clickable(board.open(provider)).semantics { contentDescription = board.spoken(provider, windows + others) }) {
        Row(GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Row(GlanceModifier.defaultWeight(), verticalAlignment = Alignment.CenterVertically) {
                WidgetProviderLogo(provider.id)
                Text(widgetShortName(provider), style = TextStyle(color = board.ink, fontSize = (12 - smaller).sp), maxLines = 1)
                if (dot) LeadDot()
            }
            windows.firstOrNull()?.let { RowValue(board, it, smaller) }
        }
        val line = if (windows.isEmpty()) widgetUnavailable(provider)
            else if (others.isEmpty()) windows.first().let { if (it.resetsAt == null) "" else resetLabel(it, board.now) }
            else board.fitting((others.size downTo 1).map { count ->
                board.pick(others, count).joinToString(" · ") { "${widgetTinyLabel(it)} ${board.value(it)}" } +
                    if (count < others.size) " · +${others.size - count}" else ""
            }, width - 16)
        Text(line, GlanceModifier.fillMaxWidth().padding(start = 16.dp), style = board.quiet(), maxLines = 1)
    }
}
