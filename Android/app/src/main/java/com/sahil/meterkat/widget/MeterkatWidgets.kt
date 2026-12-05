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
            if (state.preferences.dynamicColor)
                GlanceTheme { WidgetContent(context, state, selection, kind) }
            else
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
    val ink = if (state.preferences.dynamicColor) GlanceTheme.colors.onSurface
        else androidx.glance.color.ColorProvider(day = Color(0xFF111111), night = Color.White)
    val sub = if (state.preferences.dynamicColor) GlanceTheme.colors.onSurfaceVariant
        else androidx.glance.color.ColorProvider(day = Color(0xFF5C5C5C), night = Color(0xFFA3A3A3))
    Column(GlanceModifier.fillMaxSize().background(
        if (state.preferences.dynamicColor) GlanceTheme.colors.widgetBackground
        else androidx.glance.color.ColorProvider(day = Color.White, night = Color(0xFF111111))
    ).padding(if (size.height < 120.dp) 8.dp else 12.dp)) {
        if (size.height >= 110.dp) Row(GlanceModifier.fillMaxWidth()) {
            Text("Meterkat", GlanceModifier.defaultWeight().clickable(actionStartActivity(destination(context))),
                style = TextStyle(color = ink, fontSize = 14.sp, fontWeight = FontWeight.Bold), maxLines = 1)
            Text("↻", GlanceModifier.padding(horizontal = 8.dp).clickable(actionRunCallback<RefreshWidgetAction>()),
                style = TextStyle(color = ink, fontSize = 18.sp))
        }
        val requiresAccount = kind == WidgetKind.SINGLE || kind == WidgetKind.PROVIDER
        val providers = if (requiresAccount) listOfNotNull(account) else visible
        val limits = providers.flatMap { provider ->
            val windows = when (kind) {
                WidgetKind.SINGLE -> listOfNotNull(provider.widgetWindow(selection.window))
                WidgetKind.OVERVIEW -> provider.windows.take(1)
                else -> provider.windows
            }
            windows.map { provider to it }
        }
        when {
            state.clients.isEmpty() -> Text("Open Meterkat to pair a client.", style = TextStyle(color = ink, fontSize = 14.sp))
            requiresAccount && account == null -> Text("Choose an account in widget settings.", style = TextStyle(color = ink, fontSize = 14.sp))
            limits.isEmpty() -> Text("No limits available. Open Meterkat to check your accounts.", style = TextStyle(color = ink, fontSize = 14.sp))
            else -> {
                val primarySize = if (size.height >= 130.dp && size.width >= 160.dp) 36 else 18
                val firstHeight = if (primarySize == 36) 94 else 62
                val reserve = if (size.height >= 160.dp) 74 else 40
                val columns = if (size.width >= 300.dp && kind in listOf(WidgetKind.OVERVIEW, WidgetKind.ALL)) 2 else 1
                val capacity = if (kind == WidgetKind.SINGLE) 1 else
                    (1 + ((size.height.value - reserve - firstHeight) / 70).toInt().coerceAtLeast(0)) * columns
                limits.take(capacity).chunked(columns).forEachIndexed { row, group ->
                    Row(GlanceModifier.fillMaxWidth()) {
                        group.forEachIndexed { column, (provider, window) ->
                            val index = row * columns + column
                            Column(GlanceModifier.defaultWeight()
                                .padding(vertical = if (size.height < 110.dp) 2.dp else 4.dp,
                                    horizontal = if (column > 0) 8.dp else 0.dp)
                                .clickable(actionStartActivity(destination(context, provider.identityKey, window.id)))) {
                                Row(GlanceModifier.fillMaxWidth()) {
                                    Text(widgetLimitLabel(provider.name, window.label), GlanceModifier.defaultWeight(),
                                        style = TextStyle(color = ink, fontSize = 12.sp),
                                        maxLines = if (size.height < 110.dp) 1 else 2)
                                    if (size.height < 110.dp)
                                        Text("↻", GlanceModifier.clickable(actionRunCallback<RefreshWidgetAction>()),
                                            style = TextStyle(color = ink, fontSize = 14.sp))
                                }
                                Row(GlanceModifier.fillMaxWidth()) {
                                    Text(displayPercent(window, state.preferences.remaining, now).substringBefore(" "),
                                        style = TextStyle(color = ink, fontSize = if (index == 0) primarySize.sp else 18.sp,
                                            fontWeight = FontWeight.Bold), maxLines = 1)
                                    Text(if (state.preferences.remaining) " left" else " used",
                                        style = TextStyle(color = sub, fontSize = 12.sp), maxLines = 1)
                                }
                                if (index == 0 || size.height >= 240.dp)
                                    Text(resetLabel(window, now),
                                        style = TextStyle(color = sub, fontSize = 12.sp), maxLines = 1)
                            }
                        }
                    }
                }
                if (limits.size > capacity && size.height >= 160.dp)
                    Text("+${limits.size - capacity} more in Meterkat", style = TextStyle(color = sub, fontSize = 12.sp), maxLines = 1)
                if (size.height >= 160.dp)
                    Text(freshness(state, providers, now), style = TextStyle(color = sub, fontSize = 12.sp), maxLines = 1)
            }
        }
    }
}

internal fun widgetLimitLabel(provider: String, window: String) = "$provider · $window"

private fun displayPercent(window: UsageWindow, remaining: Boolean, now: Instant) =
    com.sahil.meterkat.ui.percent(
        if (remaining) 100 - window.effectivePercent(now) else window.effectivePercent(now)
    ) + if (remaining) " left" else " used"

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
