package com.sahil.meterkat.ui

import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.ExpandLess
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.SignalWifiOff
import androidx.compose.material.icons.filled.WarningAmber
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.sahil.meterkat.domain.*
import com.sahil.meterkat.model.*
import java.time.Instant
import java.util.Locale

/** A provider has a problem when its usage is missing, failed or only a saved copy. */
fun ProviderUsage.hasProblem(): Boolean =
    (status != "ok" && status != "no_plan") || stale || sourceIsStale

/**
 * The notice at the top of Usage: the first limit that is projected to run out before it resets.
 * An amber block with ink text, a 12dp corner and no stripe. A tap opens that window's detail.
 */
@Composable
fun NextLimitNotice(next: NextLimit, now: Instant, onClick: () -> Unit) {
    val colors = MaterialTheme.meterkat
    val budget = UsageOutlook.budget(next.window, now)
    val headline =
        "${next.provider.name} ${ChartSummary.windowName(next.window.title)} runs out ${UsageFormat.runsOutWhen(next.runsOutAt, now, next.resetsAt)}"
    val detail =
        UsageFormat.leadBeforeReset(next.runsOutAt, next.resetsAt).replaceFirstChar(Char::uppercase) +
            "." +
            (budget?.let { " Slow to ${UsageFormat.budgetSentence(it)} to make it." } ?: "")
    Row(
        Modifier.fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(colors.amber)
            .clickable(onClickLabel = "Open details", role = Role.Button, onClick = onClick)
            .padding(16.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(Icons.Default.WarningAmber, null, Modifier.size(20.dp), tint = colors.onAmber)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(headline, style = MaterialTheme.typography.labelLarge, color = colors.onAmber)
            Text(detail, style = MaterialTheme.typography.bodySmall, color = colors.onAmber)
        }
        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, Modifier.size(20.dp), tint = colors.onAmber)
    }
}

/**
 * The provider selector, pinned above the navigation bar on a solid ground so the page doesn't
 * show through. The chosen logo is ink on an amber rounded square; the others are plain ink logos.
 */
@Composable
fun ProviderSelector(
    providers: List<ProviderUsage>,
    selection: String,
    modifier: Modifier = Modifier,
    select: (String) -> Unit,
) {
    val colors = MaterialTheme.meterkat
    val listState = rememberLazyListState()
    var hover by remember { mutableStateOf<Int?>(null) }
    val slideHaptics = remember { ChartHaptics() }
    val feedbackView = androidx.compose.ui.platform.LocalView.current
    var finger by remember { mutableStateOf<Float?>(null) }
    var barWidth by remember { mutableStateOf(0) }
    val density = androidx.compose.ui.platform.LocalDensity.current.density
    val rtl = androidx.compose.ui.platform.LocalLayoutDirection.current == androidx.compose.ui.unit.LayoutDirection.Rtl
    fun itemAt(x: Float): Int? {
        val visible = listState.layoutInfo.visibleItemsInfo
        return BarSlide.item(x, barWidth.toFloat(), visible.map {
            val physical = if (rtl) barWidth - it.offset - it.size else it.offset
            physical.toFloat()..(physical + it.size).toFloat()
        })?.let { visible[it].index }
    }
    val edge = finger?.let { BarSlide.edge(it / density, barWidth / density) } ?: 0
    LaunchedEffect(edge, rtl) {
        if (edge == 0) return@LaunchedEffect
        kotlinx.coroutines.delay(250)
        while (true) {
            listState.scrollBy(edge * (if (rtl) -1 else 1) * 3f * density)
            hover = itemAt(finger ?: break)
            hover?.let { slideHaptics.update(it.toDouble(), time = System.nanoTime() / 1e9) }?.let {
                ChartFeedback.perform(feedbackView, it)
            }
            kotlinx.coroutines.delay(16)
        }
    }
    val chosenIndex = providers.indexOfFirst { it.identityKey == selection }
    // A pick from elsewhere (the next-limit notice) can be off screen: bring it into view.
    LaunchedEffect(selection, providers.size) {
        if (chosenIndex >= 0 && listState.layoutInfo.visibleItemsInfo.none { it.index == chosenIndex })
            listState.animateScrollToItem(chosenIndex)
    }
    Box(modifier.fillMaxWidth().background(colors.ground).padding(horizontal = 8.dp, vertical = 4.dp)) {
        LazyRow(
            state = listState,
            horizontalArrangement = Arrangement.spacedBy(2.dp, Alignment.CenterHorizontally),
            modifier = Modifier.fillMaxWidth().onSizeChanged { barWidth = it.width }.barSlide(
                overflow = { listState.canScrollForward || listState.canScrollBackward },
                item = ::itemAt,
                preview = { hover = it },
                move = { finger = it },
                hapticPolicy = slideHaptics,
                select = { index -> providers.getOrNull(index)?.let { select(it.identityKey) } },
            ),
        ) {
            itemsIndexed(providers, key = { _, p -> p.identityKey }) { index, p ->
                val chosen = if (hover != null) hover == index else p.identityKey == selection
                Box(
                    Modifier.size(48.dp)
                        .clip(RoundedCornerShape(12.dp))
                        .background(if (chosen) colors.amber else Color.Transparent)
                        .clickable(role = Role.Tab) { select(p.identityKey) }
                        .semantics {
                            this.selected = chosen
                            contentDescription =
                                buildString {
                                    append(p.spokenName())
                                    if (p.hasProblem()) append(", needs attention")
                                }
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    ProviderGlyph(p.id, 24, if (chosen) colors.onAmber else Color.Unspecified)
                    p.accountNumber?.let { number ->
                        // Its size stays put at large text sizes, so it can't cover the logo.
                        val density = androidx.compose.ui.platform.LocalDensity.current
                        Box(
                            Modifier.align(Alignment.TopEnd)
                                .padding(2.dp)
                                .size(16.dp)
                                .background(if (chosen) colors.onAmber else colors.ink, CircleShape),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(
                                "$number",
                                style = MaterialTheme.typography.labelSmall.copy(
                                    fontSize = with(density) { 11.dp.toSp() },
                                    lineHeight = with(density) { 14.dp.toSp() },
                                    fontWeight = androidx.compose.ui.text.font.FontWeight.Bold,
                                ),
                                color = if (chosen) Color.White else colors.ground,
                                maxLines = 1,
                            )
                        }
                    }
                    if (p.hasProblem())
                        ProblemDot(
                            if (chosen) colors.amber else colors.ground,
                            Modifier.align(Alignment.BottomEnd).padding(end = 5.dp, bottom = 5.dp),
                        )
                }
            }
        }
    }
}

/**
 * "Meterkat" in the display face with the refresh action, then the selected provider (logo, name
 * and a line of plan, account and freshness) under it.
 */
@Composable
fun UsageHeader(
    provider: ProviderUsage?,
    providers: List<ProviderUsage>,
    now: Instant,
    loading: Boolean,
    refresh: (() -> Unit)?,
) {
    val colors = MaterialTheme.meterkat
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Top) {
            Text(
                "Meterkat",
                Modifier.weight(1f).semantics { heading() },
                style = MaterialTheme.typography.headlineLarge,
                color = colors.ink,
            )
            if (refresh != null)
                IconButton(onClick = refresh, enabled = !loading) {
                    if (loading)
                        CircularProgressIndicator(
                            Modifier.size(20.dp).semantics { contentDescription = "Refreshing" },
                            strokeWidth = 2.dp,
                            color = colors.ink,
                        )
                    else Icon(Icons.Default.Refresh, "Refresh usage", tint = colors.ink)
                }
        }
        if (provider != null) {
            Row(
                Modifier.semantics(mergeDescendants = true) {},
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                ProviderGlyph(provider.id, 20)
                Text(
                    provider.name,
                    style = MaterialTheme.typography.titleLarge,
                    color = colors.ink,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            providerMeta(provider, providers.count { it.id == provider.id } > 1, now)?.let { MetaText(it) }
        }
    }
}

/** "Max 20x · sample.user@example.com · Untested · Updated 2 min ago". */
internal fun providerMeta(provider: ProviderUsage, showsAccount: Boolean, now: Instant): String? {
    val parts = mutableListOf<String>()
    provider.planLabel?.takeIf { !provider.name.contains(it, ignoreCase = true) }?.let { parts += it }
    if (showsAccount) (provider.accountTitle ?: provider.account)?.takeIf { it.isNotBlank() }?.let { parts += it }
    if (provider.untested == true) parts += "Untested"
    if (provider.status == "ok" && provider.fetchedAt != null)
        parts += if (provider.stale || provider.sourceIsStale) "Cached · ${age(provider.fetchedAt, now)}" else "Updated ${age(provider.fetchedAt, now)}"
    return parts.takeIf { it.isNotEmpty() }?.joinToString(" · ")
}

/** The made-up numbers, labelled in words: a body line and a plain link to leave them. */
@Composable
fun SampleDataLine(exit: () -> Unit, modifier: Modifier = Modifier) {
    Column(modifier) {
        Text(
            "Sample data. Pair a computer to see yours.",
            style = MaterialTheme.typography.bodyLarge,
            color = MaterialTheme.meterkat.ink,
        )
        PlainAction("Exit sample data", exit, Modifier.offset(x = (-12).dp), underline = true)
    }
}

/**
 * One provider's page: the problem notices, every window as a graph, the legend once, then the
 * "API costs and tokens" button.
 */
@Composable
fun ProviderPage(
    provider: ProviderUsage,
    prefs: UsagePreferences,
    now: Instant,
    history: UsageHistory?,
    generatedAt: String? = null,
    select: (UsageWindow) -> Unit,
    openCosts: () -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(24.dp)) {
        if (provider.sourceIsStale || provider.stale)
            Notice("Saved usage from ${provider.sourceClientName ?: "your client"}. ${provider.error.orEmpty()}".trim())
        if (provider.status != "ok")
            Notice(
                provider.error
                    ?: when (provider.status) {
                        "not_signed_in" -> "Sign in on your client to see usage."
                        "no_plan" -> "No plan with usage limits."
                        else -> "Usage is unavailable."
                    }
            )
        provider.windows.forEach { window ->
            WindowGraph(provider, window, prefs, history, generatedAt, now) { select(window) }
        }
        if (provider.windows.isNotEmpty()) UsageLegend()
        if (provider.windows.isEmpty() && provider.status == "ok")
            MetaText("No limits reported.")
        if (provider.apiCost != null || provider.breakdown != null)
            BrandListRow(
                "API costs and tokens",
                onClick = openCosts,
                trailing = {
                    Icon(
                        Icons.AutoMirrored.Filled.KeyboardArrowRight,
                        null,
                        Modifier.size(20.dp),
                        tint = MaterialTheme.meterkat.inkSecondary,
                    )
                },
            )
        if (provider.details.isNotEmpty()) ProviderDetails(provider)
    }
}

@Composable
private fun ProviderDetails(provider: ProviderUsage) {
    var expanded by rememberSaveable(provider.identityKey) { mutableStateOf(false) }
    Column {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button) { expanded = !expanded },
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                "Details",
                Modifier.weight(1f),
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.meterkat.ink,
            )
            Icon(
                if (expanded) Icons.Default.ExpandLess else Icons.Default.ExpandMore,
                if (expanded) "Collapse" else "Expand",
                tint = MaterialTheme.meterkat.ink,
            )
        }
        if (expanded)
            Column(Modifier.padding(top = 4.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                provider.details.forEach {
                    Column {
                        MetaText(it.label)
                        Text(it.value, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.meterkat.ink)
                    }
                }
            }
    }
}

/**
 * One window as a graph: its name and number in a header row, the chart with no container, then
 * the reset line. The whole block is one element for TalkBack, read as the chart's spoken summary.
 */
@Composable
internal fun WindowGraph(
    provider: ProviderUsage,
    window: UsageWindow,
    prefs: UsagePreferences,
    history: UsageHistory?,
    generatedAt: String?,
    now: Instant,
    select: (() -> Unit)?,
) {
    val colors = MaterialTheme.meterkat
    val used = window.reportedPercent(now)
    val value = ShownValue.of(used, prefs.remaining)
    val series = history?.series?.firstOrNull { it.provider == provider.identityKey && it.window == window.id }
    Column(
        Modifier.fillMaxWidth()
            .then(if (select != null) Modifier.clickable(onClickLabel = "Open details", role = Role.Button, onClick = select) else Modifier)
            .semantics(mergeDescendants = true) {}
    ) {
        // The chart's spoken summary carries the title and value, so the header stays silent.
        Row(
            Modifier.fillMaxWidth().clearAndSetSemantics {},
            verticalAlignment = Alignment.Bottom,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(
                window.title,
                Modifier.weight(1f).alignByBaseline(),
                style = MaterialTheme.typography.titleLarge,
                color = colors.ink,
            )
            Text(percent(value), Modifier.alignByBaseline(), style = MaterialTheme.typography.displayMedium, color = colors.ink)
            Text(
                if (prefs.remaining) "left" else "used",
                Modifier.alignByBaseline(),
                style = MaterialTheme.typography.bodySmall,
                color = colors.inkSecondary,
            )
        }
        Spacer(Modifier.height(8.dp))
        UsageChart(
            window,
            series?.points.orEmpty(),
            prefs.remaining,
            now,
            Modifier.fillMaxWidth().height(160.dp),
            allowProjection = provider.status == "ok" && !provider.stale && !provider.sourceIsStale,
            predictionData = series?.prediction,
            providerName = provider.name,
            updatedAt = instant(provider.fetchedAt) ?: instant(generatedAt),
        )
        val line = resetLine(window, provider, now)
        if (line != null)
            MetaText(line, Modifier.padding(top = 6.dp).clearAndSetSemantics {})
    }
}

/** "Resets Sun 9:00 AM · in 3d 21h", then "Cached" when the numbers are a saved copy. */
internal fun resetLine(window: UsageWindow, provider: ProviderUsage, now: Instant): String? {
    val reset = instant(window.resetsAt) ?: return "No reset time reported"
    val line = UsageFormat.resetLine(reset, now) ?: return null
    val cached = provider.stale || provider.sourceIsStale
    return if (cached && provider.fetchedAt != null) "$line · Cached · ${age(provider.fetchedAt, now)}" else line
}

fun percent(value: Double) = String.format(Locale.US, "%.0f%%", value)

fun compact(value: Long) =
    when {
        value >= 1_000_000 -> String.format(Locale.US, "%.1fM", value / 1_000_000.0)
        value >= 1000 -> String.format(Locale.US, "%.1fk", value / 1000.0)
        else -> value.toString()
    }

fun countdown(reset: Instant, now: Instant): String = UsageFormat.shortCountdown(reset, now)

/** The short form ("Resets in 2h 30m"), for widgets. The app uses [UsageFormat.resetLine]. */
fun resetText(window: UsageWindow, now: Instant): String =
    instant(window.resetsAt)?.let {
        if (it <= now) "Reset · awaiting update" else "Resets in ${countdown(it,now)}"
    } ?: "No reset time reported"

fun age(value: String?, now: Instant): String = relativeTime(value, now) ?: "not yet"

/** "Updated 2 minutes ago from MacBook Pro via LAN". */
fun updatedFooter(state: MeterkatState, now: Instant): String {
    val updated = "Updated ${age(state.generatedAt, now)}"
    if (state.clients.size != 1) return "$updated from ${state.clients.size} clients"
    val client = state.clients.single()
    val via =
        when (client.lastRoute?.kind) {
            "local" -> " via LAN"
            "remote" -> " via remote address"
            else -> ""
        }
    return "$updated from ${client.name}$via"
}

/** "Connected" with an amber dot while the companion answers; "Cached · 12 min ago" when it doesn't. */
@Composable
fun ConnectionStatus(state: MeterkatState, now: Instant, demo: Boolean) {
    val colors = MaterialTheme.meterkat
    if (demo) return
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        if (state.error != null)
            MetaText("Cached · ${age(state.generatedAt, now)}")
        else
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                modifier = Modifier.semantics(mergeDescendants = true) {},
            ) {
                Box(Modifier.size(8.dp).background(colors.amber, CircleShape))
                Text("Connected", style = MaterialTheme.typography.bodySmall, color = colors.ink)
            }
        MetaText(updatedFooter(state, now))
    }
}

/** The companion can't be reached, or no longer accepts this phone. The last saved numbers (if any) stay on screen below. */
@Composable
fun OfflineNote(message: String, savedAt: String?, now: Instant, rejected: Boolean = false) {
    val colors = MaterialTheme.meterkat
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(Icons.Default.SignalWifiOff, null, Modifier.padding(top = 2.dp).size(20.dp), tint = colors.ink)
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                if (rejected) "The companion no longer accepts this phone" else "Can't reach the companion",
                style = MaterialTheme.typography.labelLarge,
                color = colors.ink,
            )
            MetaText(
                if (savedAt != null) "Showing the numbers saved ${age(savedAt, now)}." else "Showing the last saved numbers."
            )
            MetaText(if (rejected) "Pair it again in Settings." else message)
        }
    }
}
