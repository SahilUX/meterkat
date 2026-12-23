package com.sahil.meterkat.widget

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.GlanceTheme
import androidx.glance.Image
import androidx.glance.ImageProvider
import androidx.glance.LocalSize
import androidx.glance.action.ActionParameters
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetManager
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.action.ActionCallback
import androidx.glance.appwidget.action.actionRunCallback
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.appwidget.provideContent
import androidx.glance.appwidget.updateAll
import androidx.glance.background
import androidx.glance.layout.Box
import androidx.glance.layout.size
import androidx.glance.semantics.contentDescription
import androidx.glance.semantics.semantics
import androidx.glance.layout.Alignment
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.width
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import com.sahil.meterkat.domain.ProviderList
import com.sahil.meterkat.MeterkatApplication
import com.sahil.meterkat.R
import com.sahil.meterkat.model.MeterkatState
import com.sahil.meterkat.model.ProviderUsage
import com.sahil.meterkat.model.UsageWindow
import java.time.Duration
import java.time.Instant
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.isActive

internal enum class WidgetKind {
    SINGLE,
    PROVIDER,
    OVERVIEW,
    ALL,
}

internal data class WidgetSelection(
    val account: String?,
    val window: String?,
    val style: String = "app",
)

internal object WidgetSelections {
    private fun store(context: Context) =
        context.getSharedPreferences("widget_selections", Context.MODE_PRIVATE)

    fun read(context: Context, id: Int) =
        WidgetSelection(
            store(context).getString("$id.account", null),
            store(context).getString("$id.window", null),
            store(context).getString("$id.style", "app") ?: "app",
        )

    fun observe(context: Context, id: Int) = callbackFlow {
        val preferences = store(context)
        val listener =
            android.content.SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
                if (key == "$id.account" || key == "$id.window" || key == "$id.style")
                    trySend(read(context, id))
            }
        preferences.registerOnSharedPreferenceChangeListener(listener)
        trySend(read(context, id))
        awaitClose { preferences.unregisterOnSharedPreferenceChangeListener(listener) }
    }
        .distinctUntilChanged()

    fun save(context: Context, id: Int, selection: WidgetSelection) {
        store(context)
            .edit()
            .putString("$id.account", selection.account)
            .putString("$id.window", selection.window)
            .putString("$id.style", selection.style)
            .apply()
    }

    fun delete(context: Context, id: Int) {
        store(context).edit().remove("$id.account").remove("$id.window").remove("$id.style").apply()
    }
}

abstract class MeterkatWidget internal constructor(private val kind: WidgetKind) :
    GlanceAppWidget() {
    override val sizeMode = SizeMode.Exact

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val repository = (context.applicationContext as MeterkatApplication).repository
        repository.widgetState()
        val widgetId = GlanceAppWidgetManager(context).getAppWidgetId(id)
        val initialSelection = WidgetSelections.read(context, widgetId)
        provideContent {
            val state by repository.state.collectAsState()
            val selections =
                remember(context, widgetId) { WidgetSelections.observe(context, widgetId) }
            val selection by selections.collectAsState(initial = initialSelection)
            GlanceTheme(
                colors =
                    androidx.glance.material3.ColorProviders(
                        com.sahil.meterkat.ui.meterkatColorScheme(false),
                        com.sahil.meterkat.ui.meterkatColorScheme(true),
                    )
            ) {
                WidgetContent(context, state, selection, kind)
            }
        }
    }

    override suspend fun onDelete(context: Context, glanceId: GlanceId) {
        WidgetSelections.delete(context, GlanceAppWidgetManager(context).getAppWidgetId(glanceId))
    }
}

class SingleLimitWidget : MeterkatWidget(WidgetKind.SINGLE)

class ProviderLimitsWidget : MeterkatWidget(WidgetKind.PROVIDER)

class UsageOverviewWidget : MeterkatWidget(WidgetKind.OVERVIEW)

class AllLimitsWidget : MeterkatWidget(WidgetKind.ALL)

class SingleLimitReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget = SingleLimitWidget()
}

class ProviderLimitsReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget = ProviderLimitsWidget()
}

class UsageOverviewReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget = UsageOverviewWidget()
}

class AllLimitsReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget = AllLimitsWidget()
}

suspend fun updateAllWidgets(context: Context) {
    SingleLimitWidget().updateAll(context)
    ProviderLimitsWidget().updateAll(context)
    UsageOverviewWidget().updateAll(context)
    AllLimitsWidget().updateAll(context)
}

class RefreshWidgetAction : ActionCallback {
    override suspend fun onAction(
        context: Context,
        glanceId: GlanceId,
        parameters: ActionParameters,
    ) {
        androidx.work.WorkManager.getInstance(context)
            .enqueueUniqueWork(
                "widget-refresh",
                androidx.work.ExistingWorkPolicy.KEEP,
                androidx.work
                    .OneTimeWorkRequestBuilder<WidgetRefreshWorker>()
                    .setConstraints(
                        androidx.work.Constraints.Builder()
                            .setRequiredNetworkType(androidx.work.NetworkType.CONNECTED)
                            .build()
                    )
                    .build(),
            )
    }
}

class WidgetRefreshWorker(context: Context, parameters: androidx.work.WorkerParameters) :
    androidx.work.CoroutineWorker(context, parameters) {
    override suspend fun doWork(): Result =
        try {
            (applicationContext as MeterkatApplication).repository.refresh()
            updateAllWidgets(applicationContext)
            Result.success()
        } catch (cancelled: kotlinx.coroutines.CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            Result.retry()
        }
}

internal fun destination(context: Context, account: String? = null, window: String? = null): Intent {
    val uri =
        Uri.Builder()
            .scheme("meterkat")
            .authority("open")
            .apply {
                account?.let { appendQueryParameter("account", it) }
                window?.let { appendQueryParameter("window", it) }
            }
            .build()
    return Intent(Intent.ACTION_VIEW, uri)
        .setPackage(context.packageName)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
}

internal val NumberFamily = androidx.glance.text.FontFamily("sans-serif-condensed")

// Glance RemoteViews text does not support bundled font resources. Keep values live
// and use the system's condensed bold for the iPhone's condensed number, rather than rasterising text.
@Composable
private fun WidgetContent(context: Context, state: MeterkatState, selection: WidgetSelection, kind: WidgetKind) {
    val size = LocalSize.current
    var now by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(Instant.now()) }
    androidx.compose.runtime.LaunchedEffect(Unit) {
        while (kotlinx.coroutines.currentCoroutineContext().isActive) {
            kotlinx.coroutines.delay(30_000)
            now = Instant.now()
        }
    }
    val visible = ProviderList.sorted(state.providers, state.preferences).filter {
        (state.preferences.providers[it.identityKey] ?: state.preferences.providers[it.id])?.enabled != false
    }
    val account = visible.find { it.identityKey == selection.account }
    val ink = androidx.glance.color.ColorProvider(day = Color(0xFF111111), night = Color.White)
    val sub = androidx.glance.color.ColorProvider(day = Color(0xFF5C5C5C), night = Color(0xFFA3A3A3))
    val padX = if (size.width < 130.dp) 8f else 12f
    val padY = if (size.height < 150.dp) 8f else 12f
    // On the smallest widgets a 48 dp button would cover most of the limits; a tap opens the app instead.
    val showRefresh = size.width >= 150.dp && size.height >= 96.dp
    val metrics = context.resources.displayMetrics
    // Large text grows less than small text from Android 14, so each size is converted on its own.
    fun dp(sp: Float) = android.util.TypedValue.applyDimension(
        android.util.TypedValue.COMPLEX_UNIT_SP, sp, metrics) / metrics.density
    val ground = GlanceModifier.fillMaxSize().background(
        androidx.glance.color.ColorProvider(day = Color.White, night = Color(0xFF111111)))
    val requiresAccount = kind == WidgetKind.SINGLE || kind == WidgetKind.PROVIDER
    val providers = if (requiresAccount) listOfNotNull(account) else visible
    val reported = providers.flatMap { provider ->
        val windows = when (kind) {
            WidgetKind.SINGLE -> listOfNotNull(provider.widgetWindow(selection.window))
            WidgetKind.OVERVIEW -> listOfNotNull(widgetHeadline(provider))
            else -> widgetWindows(provider).let { ordered ->
                val headline = widgetHeadline(provider)
                listOfNotNull(headline) + (ordered - setOfNotNull(headline))
            }
        }
        windows.map { provider to it }
    }
    if (state.clients.isEmpty() || (requiresAccount && account == null) || reported.isEmpty()) {
        val turnedOff = if (requiresAccount && account == null) state.providers.find { it.identityKey == selection.account } else null
        Box(ground) {
            Column(GlanceModifier.fillMaxSize().padding(horizontal = padX.dp, vertical = padY.dp)) {
                Row(GlanceModifier.fillMaxWidth().padding(end = if (showRefresh) 24.dp else 0.dp)) {
                    Text(
                        when {
                            state.clients.isEmpty() -> "Open Meterkat to pair a client."
                            turnedOff != null -> "${turnedOff.name} is turned off."
                            requiresAccount && account == null -> "Choose an account in widget settings."
                            requiresAccount && account?.status == "not_signed_in" -> "${account.name} isn't signed in."
                            kind == WidgetKind.SINGLE -> "This limit is unavailable. Edit this widget to choose another."
                            else -> "No limits available. Open Meterkat to check your accounts."
                        },
                        GlanceModifier.defaultWeight().clickable(actionStartActivity(destination(context))),
                        style = TextStyle(color = ink, fontSize = 14.sp),
                    )
                }
            }
            if (showRefresh) RefreshCorner(ink, padY + (widgetLine(14, ::dp) - 16) / 2, padX)
        }
        return
    }
    val (provider, window) = reported.first()
    val stale = providers.any { !providerFresh(state, it, now) }
    fun textWidth(text: String, sp: Int, bold: Boolean) = android.graphics.Paint().apply {
        textSize = dp(sp.toFloat()) * metrics.density
        // The plain face is wider than the condensed number, so what fits here fits on the widget.
        typeface = if (bold) android.graphics.Typeface.DEFAULT_BOLD else android.graphics.Typeface.DEFAULT
    }.measureText(text) / metrics.density
    val lead = widgetLead(visible, now)
    // The Overview needs room for two columns; below that it is a list like the provider widget.
    val twoColumns = kind == WidgetKind.OVERVIEW && size.width.value - 2 * padX >= 250
    if (lead != null && (kind == WidgetKind.ALL || twoColumns)) {
        val listed = boardProviders(visible)
        val board = Board(context, listed, lead, size.width.value - 2 * padX, size.height.value - 2 * padY, now,
            state.preferences.remaining,
            widgetCacheLine(listed.map { Triple(widgetShortName(it), providerTimestamp(state, it), !providerFresh(state, it, now)) }, now)
                ?.let { line -> widgetCacheLines(line, listed.filterNot { providerFresh(state, it, now) }.mapNotNull { providerTimestamp(state, it) }.minOrNull(), now) }
                .orEmpty(),
            listed.mapNotNull { providerTimestamp(state, it) }.maxOrNull(), ink, sub, ::dp, ::textWidth)
        Box(ground) {
            Box(GlanceModifier.fillMaxSize().padding(horizontal = padX.dp, vertical = padY.dp)) {
                if (twoColumns) OverviewBoard(board) else AllLimitsBoard(board)
            }
            if (showRefresh) when {
                twoColumns -> RefreshCorner(ink, padY + (widgetLine(14, ::dp) - 16) / 2, 0f, GlanceModifier.width((padX + LEAD_WIDTH).dp))
                allLimitsHasLead(board) -> RefreshCorner(ink, padY + (widgetLine(14, ::dp) - 16) / 2, padX)
                // The list starts at the top there, so the button sits beside the last line.
                else -> RefreshCorner(ink, padY + (widgetLine(12, ::dp) - 16) / 2, padX, bottom = true)
            }
        }
        return
    }
    val mode = if (state.preferences.remaining) "left" else "used"
    fun rowsOf(limits: List<Pair<ProviderUsage, UsageWindow>>) = limits.map { (rowProvider, rowWindow) ->
        val label = widgetShortLabel(rowWindow)
        WidgetRowText(if (requiresAccount) label else widgetLimitLabel(widgetShortName(rowProvider), label),
            widgetCountdown(rowWindow, now), displayPercent(rowWindow, state.preferences.remaining, now))
    }
    val percent = displayPercent(window, state.preferences.remaining, now)
    val cache = if (stale) widgetCacheAge(providers.mapNotNull { providerTimestamp(state, it) }.minOrNull(), now) else null
    val room = size.width.value - 2 * padX
    val corner = if (showRefresh) 24f else 0f
    val headerWidth = room - corner - 16 - if (stale) 16 else 0
    fun planOf(rows: List<WidgetRowText>) = widgetPlan(room, size.height.value - 2 * padY, rows, resetLabel(window, now), widgetMetaLines(window, now),
        mode, cache, allowList = requiresAccount, name = provider.name, limitName = widgetShortLabel(window), dp = ::dp,
        headerWidth = headerWidth,
        textWidth = ::textWidth)
    val urgent = reported.indices.filter { kind == WidgetKind.PROVIDER && reported[it].second.effectivePercent(now) >= 90 }.toSet()
    val limits = widgetOrder(reported.size, planOf(rowsOf(reported)).shown, urgent).map { reported[it] }
    val rows = rowsOf(limits)
    val plan = planOf(rows)
    val headerLine = widgetLine(plan.label, ::dp)
    val hidden = if (kind == WidgetKind.PROVIDER) rows.size - plan.shown else 0
    val wordBesideName = plan.mode == WidgetModePlace.HEADER && plan.header != WidgetHeader.MODE
    val modeTitle = mode.replaceFirstChar(Char::uppercase)
    val hiddenSpoken = if (hidden == 1) "1 more limit" else "$hidden more limits"
    val showHidden = hidden > 0 && (plan.header != WidgetHeader.MODE ||
        textWidth(modeTitle, plan.label, true) + 4 + textWidth("+$hidden", plan.body, false) + 3 <= headerWidth)
    val body = plan.body.sp
    val open = actionStartActivity(destination(context, provider.identityKey, window.id))
    Box(ground) {
        Column(GlanceModifier.fillMaxSize().padding(horizontal = padX.dp, vertical = padY.dp)) {
            if (plan.header != WidgetHeader.NONE) Row(GlanceModifier.fillMaxWidth().height(headerLine.dp).padding(end = corner.dp).clickable(open),
                verticalAlignment = Alignment.CenterVertically) {
                WidgetProviderLogo(provider.id)
                Text(
                    when (plan.header) {
                        WidgetHeader.NAME_AND_LIMIT -> widgetLimitLabel(provider.name, widgetShortLabel(window))
                        WidgetHeader.LIMIT -> widgetShortLabel(window)
                        WidgetHeader.MODE -> modeTitle
                        WidgetHeader.NAME, WidgetHeader.NONE -> provider.name
                    },
                    // Glance can't let a name shrink and still hug the word after it.
                    (if (wordBesideName) GlanceModifier else GlanceModifier.defaultWeight()).semantics {
                        if (plan.header == WidgetHeader.MODE || plan.header == WidgetHeader.LIMIT)
                            contentDescription = widgetLimitLabel(provider.name, if (plan.header == WidgetHeader.MODE) mode else widgetShortLabel(window)) +
                                if (hidden > 0 && !showHidden) ", $hiddenSpoken" else ""
                    },
                    style = TextStyle(color = ink, fontSize = plan.label.sp, fontWeight = FontWeight.Medium), maxLines = 1)
                if (wordBesideName)
                    Text(mode, GlanceModifier.defaultWeight().padding(start = 4.dp), style = TextStyle(color = sub, fontSize = body), maxLines = 1)
                if (showHidden)
                    // The mark keeps the plus sign in front in right-to-left languages.
                    Text("\u200E+$hidden", GlanceModifier.padding(start = 4.dp)
                        .semantics { contentDescription = hiddenSpoken },
                        style = TextStyle(color = sub, fontSize = body), maxLines = 1)
                // Without room for the "Cached" line, a clock marks an old reading.
                if (stale && !plan.showCache)
                    Image(ImageProvider(R.drawable.ic_widget_cached), "Cached reading",
                        GlanceModifier.size(16.dp).padding(start = 4.dp),
                        colorFilter = androidx.glance.ColorFilter.tint(sub))
            }
            if (plan.style == WidgetStyle.FULL) {
                Text(widgetLeadLabel(window), GlanceModifier.fillMaxWidth().clickable(open),
                    style = TextStyle(color = sub, fontSize = body), maxLines = 1)
                // The iPhone's small widget pushes the value to the bottom; a tall list of many providers starts at the top.
                androidx.glance.layout.Spacer(if (requiresAccount) GlanceModifier.defaultWeight() else GlanceModifier.height(4.dp))
            }
            if (plan.value != null) {
                Row(GlanceModifier.fillMaxWidth().padding(top = if (plan.style == WidgetStyle.FULL) 0.dp else plan.gap.dp).clickable(open), verticalAlignment = Alignment.Bottom) {
                    Text(percent, GlanceModifier.semantics { contentDescription = spokenPercent(percent, mode, plan) },
                        style = TextStyle(color = ink, fontSize = plan.value.sp, fontWeight = FontWeight.Bold,
                            fontFamily = NumberFamily), maxLines = 1)
                    if (plan.mode == WidgetModePlace.VALUE)
                        Text(mode, GlanceModifier.padding(start = 4.dp), style = TextStyle(color = sub, fontSize = body), maxLines = 1)
                }
                if (plan.meta != null)
                    Text(plan.meta, GlanceModifier.fillMaxWidth().clickable(open),
                        style = TextStyle(color = sub, fontSize = body), maxLines = 1)
            }
            if (plan.showCache && cache != null)
                Text(cache, GlanceModifier.fillMaxWidth(), style = TextStyle(color = sub, fontSize = body), maxLines = 1)
            val from = if (plan.value == null) 0 else 1
            // On a one-line widget the limit's name comes before the logo.
            val logo = provider.id.takeIf { plan.header == WidgetHeader.NONE &&
                16 + textWidth(rows[0].label, plan.body, false) + 8 + textWidth(percent, plan.label, true) + 3 <= room - corner }
            val onlyLine = if (plan.header != WidgetHeader.NONE) null else listOfNotNull(widgetLimitLabel(provider.name, widgetShortLabel(window)),
                if (stale) "cached reading" else null, if (hidden > 0) hiddenSpoken else null).joinToString()
            // Glance draws at most ten children per container.
            limits.zip(rows).subList(from, plan.shown).zip(plan.resets).chunked(10).take(5).forEach { chunk ->
                Column(GlanceModifier.fillMaxWidth().padding(top = if (plan.style == WidgetStyle.FULL) 4.dp else 0.dp)) {
                    chunk.forEach { (item, showReset) ->
                        val (limit, row) = item
                        WidgetLimitRow(row, showReset, plan, mode, logo, onlyLine, ink, sub, GlanceModifier.fillMaxWidth()
                            .padding(top = plan.gap.dp, end = if (onlyLine != null) corner.dp else 0.dp)
                            .clickable(actionStartActivity(destination(context, limit.first.identityKey, limit.second.id))))
                    }
                }
            }
        }
        if (showRefresh) RefreshCorner(ink, padY + (headerLine - 16) / 2, padX)
    }
}

/** "Week    2d 18h   17%": the label gives way first, so the value is never cut off. */
@Composable
private fun WidgetLimitRow(
    row: WidgetRowText,
    showReset: Boolean,
    plan: WidgetPlan,
    mode: String,
    logo: String?,
    spoken: String?,
    ink: androidx.glance.unit.ColorProvider,
    sub: androidx.glance.unit.ColorProvider,
    modifier: GlanceModifier,
) {
    val quiet = TextStyle(color = sub, fontSize = plan.body.sp)
    Row(modifier, verticalAlignment = Alignment.Bottom) {
        logo?.let { WidgetProviderLogo(it) }
        Text(row.label, GlanceModifier.defaultWeight().semantics { contentDescription = spoken ?: row.label },
            style = quiet, maxLines = 1)
        if (showReset && row.countdown != null)
            Text(row.countdown, GlanceModifier.padding(start = 4.dp), style = quiet, maxLines = 1)
        Text(row.percent, GlanceModifier.padding(start = 8.dp).semantics { contentDescription = spokenPercent(row.percent, mode, plan) },
            style = TextStyle(color = ink, fontSize = plan.label.sp, fontWeight = FontWeight.Medium), maxLines = 1)
        if (plan.mode == WidgetModePlace.ROWS) Text(mode, GlanceModifier.padding(start = 4.dp), style = quiet, maxLines = 1)
    }
}

/** TalkBack reads "used" or "left" with the number, unless the text next to it already says so. */
private fun spokenPercent(percent: String, mode: String, plan: WidgetPlan) =
    if (plan.mode == WidgetModePlace.VALUE || plan.mode == WidgetModePlace.ROWS) percent else "$percent $mode"

@Composable
internal fun WidgetProviderLogo(id: String) {
    val resource = com.sahil.meterkat.ui.providerLogoResource(id) ?: return
    val color = androidx.glance.color.ColorProvider(
        day = com.sahil.meterkat.ui.providerColor(id, false),
        night = com.sahil.meterkat.ui.providerColor(id, true),
    )
    Image(ImageProvider(resource), null, GlanceModifier.size(16.dp).padding(end = 4.dp),
        colorFilter = androidx.glance.ColorFilter.tint(color))
}

/** A 48 dp touch area over the widget's top or [bottom] corner, with the icon [edge] and [end] dp from the edges. */
@Composable
private fun RefreshCorner(ink: androidx.glance.unit.ColorProvider, edge: Float, end: Float,
    width: GlanceModifier = GlanceModifier.fillMaxWidth(), bottom: Boolean = false) {
    val corner = if (bottom) Alignment.BottomEnd else Alignment.TopEnd
    Box(if (bottom) GlanceModifier.fillMaxSize() else width, contentAlignment = corner) {
        Box(
            GlanceModifier.size(48.dp).clickable(actionRunCallback<RefreshWidgetAction>())
                .semantics { contentDescription = "Refresh usage" }
                .padding(top = if (bottom) 0.dp else edge.dp, bottom = if (bottom) edge.dp else 0.dp, end = end.dp),
            contentAlignment = corner,
        ) {
            Image(ImageProvider(R.drawable.ic_widget_refresh), null, GlanceModifier.size(16.dp),
                colorFilter = androidx.glance.ColorFilter.tint(ink))
        }
    }
}

internal fun widgetLimitLabel(provider: String, window: String) = "$provider · $window"

internal fun displayPercent(window: UsageWindow, remaining: Boolean, now: Instant) =
    com.sahil.meterkat.ui.percent(
        if (remaining) 100 - window.effectivePercent(now) else window.effectivePercent(now)
    )

internal fun resetLabel(window: UsageWindow, now: Instant) =
    com.sahil.meterkat.ui.resetText(window, now)

private fun providerTimestamp(state: MeterkatState, provider: ProviderUsage) =
    com.sahil.meterkat.model.instant(
        provider.fetchedAt
            ?: state.clients.find { it.id == provider.sourceClientId }?.snapshot?.generatedAt
            ?: state.generatedAt
    )

private fun providerFresh(state: MeterkatState, provider: ProviderUsage, now: Instant) =
    !provider.stale &&
        !provider.sourceIsStale &&
        provider.status == "ok" &&
        providerTimestamp(state, provider)?.let {
            !it.isAfter(now.plusSeconds(30)) && Duration.between(it, now).toMinutes() < 15
        } == true
