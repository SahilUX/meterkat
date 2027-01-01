package com.sahil.meterkat.widget

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.text.format.DateFormat
import android.view.View
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.unit.dp
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.ImageProvider
import androidx.glance.LocalSize
import androidx.glance.action.Action
import androidx.glance.action.clickable
import androidx.glance.appwidget.AndroidRemoteViews
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetManager
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.appwidget.appWidgetBackground
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.provideContent
import androidx.glance.appwidget.updateAll
import androidx.glance.background
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.fillMaxHeight
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.width
import androidx.glance.semantics.contentDescription
import androidx.glance.semantics.semantics
import com.sahil.meterkat.MeterkatApplication
import com.sahil.meterkat.R
import com.sahil.meterkat.domain.ProviderList
import com.sahil.meterkat.model.MeterkatState
import com.sahil.meterkat.model.ProviderUsage
import com.sahil.meterkat.model.UsageWindow
import com.sahil.meterkat.model.instant
import java.time.Duration
import java.time.Instant
import java.util.Date
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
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
    val windowName: String? = null,
)

internal object WidgetSelections {
    private fun store(context: Context) =
        context.getSharedPreferences("widget_selections", Context.MODE_PRIVATE)

    fun read(context: Context, id: Int) =
        WidgetSelection(
            store(context).getString("$id.account", null),
            store(context).getString("$id.window", null),
            store(context).getString("$id.style", "app") ?: "app",
            store(context).getString("$id.windowName", null),
        )

    fun observe(context: Context, id: Int) = callbackFlow {
        val preferences = store(context)
        val listener =
            android.content.SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
                if (key == "$id.account" || key == "$id.window" || key == "$id.style" || key == "$id.windowName")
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
            .putString("$id.windowName", selection.windowName)
            .apply()
    }

    fun delete(context: Context, id: Int) {
        store(context).edit().remove("$id.account").remove("$id.window").remove("$id.style").remove("$id.windowName").apply()
    }
}

abstract class MeterkatWidget internal constructor(private val kind: WidgetKind) :
    GlanceAppWidget() {
    override val sizeMode = SizeMode.Exact

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val repository = (context.applicationContext as MeterkatApplication).repository
        repository.widgetState()
        val manager = GlanceAppWidgetManager(context)
        val widgetId = manager.getAppWidgetId(id)
        val initialSelection = WidgetSelections.read(context, widgetId)
        provideContent {
            val state by repository.state.collectAsState()
            val selections =
                remember(context, widgetId) { WidgetSelections.observe(context, widgetId) }
            val selection by selections.collectAsState(initial = initialSelection)
            var now by remember { mutableStateOf(Instant.now()) }
            LaunchedEffect(Unit) {
                while (currentCoroutineContext().isActive) {
                    delay(30_000)
                    now = Instant.now()
                }
            }
            WidgetContent(context, state, selection, kind, now)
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

/** Whether any Meterkat widget is on the home screen. */
internal fun hasPlacedWidgets(context: Context): Boolean {
    val manager = AppWidgetManager.getInstance(context)
    return listOf(
            SingleLimitReceiver::class.java,
            ProviderLimitsReceiver::class.java,
            UsageOverviewReceiver::class.java,
            AllLimitsReceiver::class.java,
        )
        .any { manager.getAppWidgetIds(ComponentName(context, it)).isNotEmpty() }
}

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

/** The launcher draws the picture and tints it for light or dark; the areas over it carry the tap and what TalkBack reads. */
@Composable
private fun WidgetContent(context: Context, state: MeterkatState, selection: WidgetSelection, kind: WidgetKind, now: Instant) {
    val size = LocalSize.current
    val painter = remember(context) { WidgetPainter(context) }
    val families = when (kind) {
        WidgetKind.SINGLE, WidgetKind.PROVIDER -> listOf(Family.SMALL)
        WidgetKind.OVERVIEW -> listOf(Family.MEDIUM, Family.SMALL)
        WidgetKind.ALL -> listOf(Family.EXTRA_LARGE, Family.LARGE, Family.MEDIUM, Family.SMALL)
    }
    val (family, width, height) = widgetFamily(size.width.value, size.height.value, families)
    val sheet = Sheet(width, height, context.resources.configuration.fontScale, painter::advance)
    val shown = sheet.draw(context, state, selection, kind, family, now)
    val x = (size.width.value - width) / 2
    val y = (size.height.value - height) / 2
    val open = actionStartActivity(destination(context, shown?.first?.identityKey, shown?.second?.id))
    Box(GlanceModifier.fillMaxSize().appWidgetBackground().background(ImageProvider(R.drawable.widget_ground)).cornerRadius(22.dp)) {
        AndroidRemoteViews(painter.remoteViews(sheet, x, y), GlanceModifier.fillMaxSize())
        val split = sheet.split
        if (split == null) SpokenColumn(sheet, 0, y, open, GlanceModifier.fillMaxSize())
        else Row(GlanceModifier.fillMaxSize()) {
            // The picture never mirrors, but a Row does.
            val mirrored = context.resources.configuration.layoutDirection == View.LAYOUT_DIRECTION_RTL
            if (mirrored) SpokenColumn(sheet, 1, y, open, GlanceModifier.defaultWeight().fillMaxHeight())
            SpokenColumn(sheet, 0, y, open, GlanceModifier.width((x + split).dp).fillMaxHeight())
            if (!mirrored) SpokenColumn(sheet, 1, y, open, GlanceModifier.defaultWeight().fillMaxHeight())
        }
    }
}

@Composable
private fun SpokenColumn(sheet: Sheet, column: Int, top: Float, open: Action, modifier: GlanceModifier) {
    val parts = sheet.spoken.filter { it.column == column }.sortedBy { it.y }
    if (parts.isEmpty()) return Box(modifier.clickable(open)) {}
    val heights = parts.mapIndexed { index, part ->
        val next = parts.getOrNull(index + 1)?.y ?: return@mapIndexed null
        next - part.y + if (index == 0) top + part.y else 0f
    }
    Column(modifier) {
        // Glance draws at most ten children per container.
        val chunks = parts.zip(heights).chunked(10)
        chunks.forEachIndexed { index, chunk ->
            Column(GlanceModifier.fillMaxWidth().then(if (index == chunks.lastIndex) GlanceModifier.defaultWeight() else GlanceModifier)) {
                chunk.forEach { (part, height) ->
                    Box(GlanceModifier.fillMaxWidth().then(if (height == null) GlanceModifier.defaultWeight() else GlanceModifier.height(height.dp))
                        .clickable(open).semantics { contentDescription = part.text }) {}
                }
            }
        }
    }
}

/** Draws the widget for [state], and returns what a tap opens: the provider widgets open their provider, the others the app. */
internal fun Sheet.draw(context: Context, state: MeterkatState, selection: WidgetSelection, kind: WidgetKind, family: Family,
    now: Instant): Pair<ProviderUsage, UsageWindow?>? {
    if (state.clients.isEmpty()) {
        message(WIDGET_NOT_PAIRED, Tone.INK, link = family != Family.RECTANGULAR)
        return null
    }
    val enabled = ProviderList.displayed(state.providers, state.preferences, now)
    val updated = instant(state.generatedAt)?.let {
        listOfNotNull("Updated " + DateFormat.getTimeFormat(context).format(Date.from(it)), state.clients.first().snapshot?.host).joinToString(" · ")
    }
    val data = WidgetData(enabled, now, state.preferences.remaining,
        { WidgetReading(widgetRowName(it, 14), providerTimestamp(state, it), !providerFresh(state, it, now)) }, updated)

    if (kind == WidgetKind.SINGLE || kind == WidgetKind.PROVIDER) {
        fun name(provider: ProviderUsage) = if (kind == WidgetKind.PROVIDER) null
            else widgetSelectedLimitName(provider, selection.window, selection.windowName)
        fun unavailable(provider: ProviderUsage, value: String, reason: String) {
            val limit = if (kind == WidgetKind.PROVIDER) null else name(provider)
            unavailable(family, provider, limit, value, reason, limit?.let {
                widgetShortLabel(provider.widgetWindow(selection.window) ?: UsageWindow(selection.window.orEmpty(), label = it, percent = 0.0))
            })
        }
        val provider = selection.account?.let { chosen -> enabled.find { it.answersTo(chosen) } }
        if (provider == null) {
            val saved = selection.account?.let { chosen -> state.providers.find { it.answersTo(chosen) } }
            val missing = selection.account?.let(::widgetMissing)
            when {
                saved?.status == "not_signed_in" && state.preferences.providers[saved.id]?.enabled != false ->
                    unavailable(saved, "N/A", widgetUnavailable(saved))
                saved != null -> {
                    val several = ProviderList.accounts(saved.id, state.providers, state.preferences).size > 1
                    val named = if (several && saved.account != null) saved.copy(accountPeers = listOf(saved.account), accountPosition = 0) else saved
                    unavailable(named, "Off", WIDGET_TURNED_OFF)
                }
                missing != null -> unavailable(missing, "N/A", WIDGET_ACCOUNT_GONE)
                else -> message(if (selection.account.isNullOrEmpty()) "Choose an account in widget settings." else WIDGET_ACCOUNT_GONE)
            }
            return null
        }
        val window = if (kind == WidgetKind.SINGLE) provider.widgetWindow(selection.window) else widgetHeadline(provider)
        when {
            window == null -> unavailable(provider, "N/A", widgetUnavailable(provider))
            family == Family.RECTANGULAR -> rectangular(data, provider, window,
                if (kind == WidgetKind.SINGLE) emptyList() else data.rows(widgetWindows(provider) - window, 3).map { widgetTinyLabel(it) to it })
            kind == WidgetKind.SINGLE -> usageLimit(data, provider, window)
            else -> providerLimits(data, provider)
        }
        return provider to window
    }

    val providers = widgetProviders(enabled)
    val lead = widgetLead(providers, now) { widgetFace(it, now) }
    when {
        providers.isEmpty() -> message(when {
            state.generatedAt == null -> "No data yet. Open Meterkat to refresh."
            enabled.isEmpty() && state.providers.isNotEmpty() -> "All providers are turned off in Meterkat."
            enabled.isNotEmpty() -> "None of your providers is signed in on your computer."
            else -> "Your computer isn't reporting any enabled provider."
        })
        family == Family.LARGE || family == Family.EXTRA_LARGE -> allLimits(data, providers, tall = family == Family.EXTRA_LARGE)
        family == Family.MEDIUM -> overview(data, providers)
        lead == null -> message(providers.joinToString { "${widgetWholeName(it)}: ${widgetUnavailable(it)}" })
        family == Family.SMALL -> smallOverview(data, providers)
        else -> rectangular(data, lead.first, lead.second,
            data.providerRows(providers - lead.first, 3).mapNotNull { other -> widgetFace(other, now)?.let { widgetRowName(other, 8) to it } })
    }
    return null
}

private fun Sheet.unavailable(family: Family, provider: ProviderUsage, windowName: String?, value: String, reason: String, shortWindow: String?) {
    if (family == Family.RECTANGULAR) message("${if (provider.accountPeers == null) provider.name else widgetWholeName(provider)}: $reason") else unavailable(provider, windowName, value, reason, shortWindow)
}

private fun providerTimestamp(state: MeterkatState, provider: ProviderUsage) =
    instant(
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
