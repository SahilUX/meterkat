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
import androidx.glance.layout.padding
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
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

private fun destination(context: Context, account: String? = null, window: String? = null): Intent {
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

// Glance RemoteViews text does not support bundled font resources. Keep values live
// and use system bold rather than rasterising text or the widget.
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
    val visible = state.providers.filter {
        (state.preferences.providers[it.identityKey] ?: state.preferences.providers[it.id])?.enabled != false
    }
    val account = visible.find { it.identityKey == selection.account }
    val ink = androidx.glance.color.ColorProvider(day = Color(0xFF111111), night = Color.White)
    val sub = androidx.glance.color.ColorProvider(day = Color(0xFF5C5C5C), night = Color(0xFFA3A3A3))
    Column(GlanceModifier.fillMaxSize().background(
        androidx.glance.color.ColorProvider(day = Color.White, night = Color(0xFF111111))
    ).padding(if (size.height < 120.dp) 8.dp else 12.dp)) {
        val requiresAccount = kind == WidgetKind.SINGLE || kind == WidgetKind.PROVIDER
        val providers = if (requiresAccount) listOfNotNull(account) else visible
        val limits = providers.flatMap { provider ->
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
        if (state.clients.isEmpty() || (requiresAccount && account == null) || limits.isEmpty()) {
            Row(GlanceModifier.fillMaxWidth()) {
                Text(
                    when {
                        state.clients.isEmpty() -> "Open Meterkat to pair a client."
                        requiresAccount && account == null -> "Choose an account in widget settings."
                        kind == WidgetKind.SINGLE -> "This limit is unavailable. Edit this widget to choose another."
                        else -> "No limits available. Open Meterkat to check your accounts."
                    },
                    GlanceModifier.defaultWeight().clickable(actionStartActivity(destination(context))),
                    style = TextStyle(color = ink, fontSize = 14.sp),
                )
                RefreshButton(ink)
            }
        } else {
            val (provider, window) = limits.first()
            val others = if (kind == WidgetKind.SINGLE) emptyList() else limits.drop(1)
            val stale = providers.any { !providerFresh(state, it, now) }
            // Large text grows less than small text from Android 14, so each size is converted on its own.
            val metrics = context.resources.displayMetrics
            fun dp(sp: Float) = android.util.TypedValue.applyDimension(
                android.util.TypedValue.COMPLEX_UNIT_SP, sp, metrics) / metrics.density
            fun textWidth(text: String, sp: Float, typeface: android.graphics.Typeface) =
                android.graphics.Paint().apply { textSize = dp(sp) * metrics.density; this.typeface = typeface }
                    .measureText(text) / metrics.density
            // Too narrow for a 48 dp refresh button beside the name; a tap opens the app instead.
            val showRefresh = size.width >= 150.dp
            val padding = if (size.height < 120.dp) 16 else 24
            // The shortest widgets name the limit on the provider's line, to leave room for the value.
            val twoLineTitle = size.height >= 96.dp
            val line = maxOf(dp(12f), 12f) * 1.5f
            val title = if (twoLineTitle) line * 1.9f else line * 0.95f
            val header = if (showRefresh && twoLineTitle) maxOf(48f, title) else title
            val room = size.height.value - padding - header
            val percent = displayPercent(window, state.preferences.remaining, now)
            val mode = if (state.preferences.remaining) "left" else "used"
            val value = widgetValue(room, size.width.value - padding, if (size.width < 240.dp) 36 else 44, ::dp,
                { textWidth(percent, it.toFloat(), android.graphics.Typeface.DEFAULT_BOLD) },
                textWidth(" $mode", 12f, android.graphics.Typeface.DEFAULT))
            val fit = widgetFit(room - value.height, others.size, stale, line)
            val hidden = if (kind == WidgetKind.PROVIDER) others.size - fit.rows else 0
            val open = actionStartActivity(destination(context, provider.identityKey, window.id))
            Row(GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Column(GlanceModifier.defaultWeight().clickable(open)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        WidgetProviderLogo(provider.id)
                        Text(if (twoLineTitle) provider.name else widgetLimitLabel(provider.name, widgetShortLabel(window)),
                            GlanceModifier.defaultWeight(),
                            style = TextStyle(color = ink, fontSize = 12.sp, fontWeight = FontWeight.Medium), maxLines = 1)
                        // On the shortest widgets the clock needs this room, so the limit keeps its name.
                        if (hidden > 0 && (twoLineTitle || !stale))
                            Text("+$hidden", GlanceModifier.padding(start = 4.dp)
                                .semantics { contentDescription = if (hidden == 1) "1 more limit" else "$hidden more limits" },
                                style = TextStyle(color = sub, fontSize = 12.sp), maxLines = 1)
                        // Without room for the "Updated" line, a clock marks an old reading.
                        if (stale && !fit.showFreshness)
                            Image(ImageProvider(R.drawable.ic_widget_cached), "Cached reading",
                                GlanceModifier.size(16.dp).padding(start = 4.dp),
                                colorFilter = androidx.glance.ColorFilter.tint(sub))
                    }
                    if (twoLineTitle) Text(widgetLeadLabel(window), style = TextStyle(color = sub, fontSize = 12.sp), maxLines = 1)
                }
                if (showRefresh && twoLineTitle) RefreshButton(ink)
            }
            Row(GlanceModifier.fillMaxWidth().clickable(open), verticalAlignment = Alignment.Bottom) {
                Text(percent, GlanceModifier.semantics { contentDescription = "$percent $mode" },
                    style = TextStyle(color = ink, fontSize = value.size.sp, fontWeight = FontWeight.Bold), maxLines = 1)
                if (value.showMode)
                    Text(" $mode", style = TextStyle(color = sub, fontSize = 12.sp), maxLines = 1)
            }
            if (fit.showReset)
                Text(resetLabel(window, now),
                    style = TextStyle(color = sub, fontSize = 12.sp), maxLines = 1)
            // Glance draws at most ten children per container.
            others.take(fit.rows).chunked(10).take(5).forEach { chunk ->
                Column(GlanceModifier.fillMaxWidth()) {
                    chunk.forEach { (otherProvider, otherWindow) ->
                        val label = widgetShortLabel(otherWindow)
                        WidgetLimitRow(
                            if (kind == WidgetKind.PROVIDER) label else widgetLimitLabel(otherProvider.name, label),
                            widgetCountdown(otherWindow, now).takeIf { size.width >= 130.dp },
                            displayPercent(otherWindow, state.preferences.remaining, now), mode,
                            ink, sub,
                            GlanceModifier.fillMaxWidth().clickable(
                                actionStartActivity(destination(context, otherProvider.identityKey, otherWindow.id))),
                        )
                    }
                }
            }
            if (fit.showFreshness)
                Text(freshness(state, providers, now), style = TextStyle(color = sub, fontSize = 12.sp), maxLines = 1)
        }
    }
}

/** "Week    2d 18h   17%": the label gives way first, so the value is never cut off. */
@Composable
private fun WidgetLimitRow(
    label: String,
    countdown: String?,
    percent: String,
    mode: String,
    ink: androidx.glance.unit.ColorProvider,
    sub: androidx.glance.unit.ColorProvider,
    modifier: GlanceModifier,
) {
    Row(modifier) {
        Text(label, GlanceModifier.defaultWeight(), style = TextStyle(color = sub, fontSize = 12.sp), maxLines = 1)
        if (countdown != null)
            Text(countdown, GlanceModifier.padding(start = 4.dp), style = TextStyle(color = sub, fontSize = 12.sp), maxLines = 1)
        Text(percent, GlanceModifier.padding(start = 8.dp).semantics { contentDescription = "$percent $mode" }, style = TextStyle(color = ink, fontSize = 12.sp), maxLines = 1)
    }
}

@Composable
private fun WidgetProviderLogo(id: String) {
    val resource = com.sahil.meterkat.ui.providerLogoResource(id) ?: return
    val color = androidx.glance.color.ColorProvider(
        day = com.sahil.meterkat.ui.providerColor(id, false),
        night = com.sahil.meterkat.ui.providerColor(id, true),
    )
    Image(ImageProvider(resource), null, GlanceModifier.size(16.dp).padding(end = 4.dp),
        colorFilter = androidx.glance.ColorFilter.tint(color))
}

@Composable
private fun RefreshButton(ink: androidx.glance.unit.ColorProvider) {
    Box(
        GlanceModifier.size(48.dp).clickable(actionRunCallback<RefreshWidgetAction>())
            .semantics { contentDescription = "Refresh usage" },
        contentAlignment = Alignment.Center,
    ) {
        Text("↻", style = TextStyle(color = ink, fontSize = 14.sp), maxLines = 1)
    }
}

internal fun widgetLimitLabel(provider: String, window: String) = "$provider · $window"

private fun displayPercent(window: UsageWindow, remaining: Boolean, now: Instant) =
    com.sahil.meterkat.ui.percent(
        if (remaining) 100 - window.effectivePercent(now) else window.effectivePercent(now)
    )

private fun resetLabel(window: UsageWindow, now: Instant) =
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

private fun freshness(state: MeterkatState, displayed: List<ProviderUsage>, now: Instant): String {
    val timestamp =
        displayed.mapNotNull { providerTimestamp(state, it) }.minOrNull()
            ?: com.sahil.meterkat.model.instant(state.generatedAt)
    val age = timestamp?.let { Duration.between(it, now).toMinutes().coerceAtLeast(0) }
    val updated =
        when {
            age == null -> "No update time"
            age < 1 -> "Updated just now"
            age < 60 -> "Updated ${age}m ago"
            age < 1440 -> "Updated ${age / 60}h ago"
            else -> "Updated ${age / 1440}d ago"
        }
    return "$updated${if(displayed.any { !providerFresh(state, it, now) }) " · stale" else ""}${if(state.error != null) " · refresh failed" else ""}"
}
