package com.sahil.meterkat

import android.widget.FrameLayout
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import com.sahil.meterkat.domain.*
import com.sahil.meterkat.model.*
import com.sahil.meterkat.widget.*
import java.time.Instant

/** Made-up accounts: four for Claude, the third with an error and the fourth hidden, and two for ChatGPT. */
internal object DebugAccounts {
    private fun usage(id: String, name: String, account: String, plan: String, percent: Double, now: Instant, status: String = "ok") =
        ProviderUsage(
            id = id, name = name, plan = plan, account = account, status = status, fetchedAt = now.toString(),
            windows = if (status != "ok") emptyList() else listOf(
                UsageWindow("five_hour", "session", "5-hour", percent, now.plusSeconds(5_100).toString(), 18_000),
                UsageWindow("weekly", "weekly", "Weekly", percent / 2, now.plusSeconds(250_000).toString(), 604_800),
            ),
        )

    fun client(now: Instant): ClientRecord {
        val sample = DemoData.client(now)
        return sample.copy(name = "Studio Mac", role = "owner", history = null, snapshot = sample.snapshot?.copy(host = "Studio Mac", providers = listOf(
            usage("claude", "Claude", "sam@example.com", "Ultra", 42.0, now),
            usage("claude", "Claude", "second.account@example.com", "Max", 88.0, now),
            usage("claude", "Claude", "~/.claude-work", "Max", 0.0, now, "error"),
            usage("claude", "Claude", "old.login@example.com", "Pro", 3.0, now),
            usage("openai", "ChatGPT", "sam@example.com", "Plus", 35.0, now),
            usage("openai", "ChatGPT", "studio@example.com", "Pro", 12.0, now),
        )))
    }

    fun preferences(now: Instant): UsagePreferences {
        val claude = client(now).snapshot!!.providers.filter { it.id == "claude" }
        val own = ProviderList.setAlerts(ProviderPreferences(limitThreshold = 90.0), claude[1], UsagePreferences(graphs = true))
        return ProviderList.setShown(false, claude[3], own)
    }
}

/** The widgets as a launcher draws them, without placing them. */
@Composable
internal fun DebugWidgets(state: MeterkatState, now: Instant) {
    val accounts = ProviderList.displayed(state.providers, state.preferences, now)
    val hidden = ProviderList.hidden(state.providers, state.preferences).firstOrNull()
    fun chosen(index: Int) = WidgetSelection(accounts.getOrNull(index)?.identityKey, "five_hour", windowName = "5-hour")
    Column(Modifier.verticalScroll(rememberScrollState()).padding(12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            DebugWidget(state, now, WidgetKind.SINGLE, chosen(1), 172, 172)
            DebugWidget(state, now, WidgetKind.PROVIDER, chosen(1), 172, 172)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            DebugWidget(state, now, WidgetKind.SINGLE, WidgetSelection(hidden?.identityKey, "five_hour", windowName = "5-hour"), 172, 172)
            DebugWidget(state, now, WidgetKind.PROVIDER, chosen(2), 172, 172)
        }
        DebugWidget(state, now, WidgetKind.OVERVIEW, WidgetSelection(null, null), 354, 172)
        DebugWidget(state, now, WidgetKind.ALL, WidgetSelection(null, null), 354, 380)
        DebugWidget(state, now, WidgetKind.SINGLE, chosen(1), 150, 80)
    }
}

@Composable
private fun DebugWidget(state: MeterkatState, now: Instant, kind: WidgetKind, selection: WidgetSelection, width: Int, height: Int) {
    AndroidView({ context ->
        val painter = WidgetPainter(context)
        val families = when (kind) {
            WidgetKind.SINGLE, WidgetKind.PROVIDER -> listOf(Family.SMALL)
            WidgetKind.OVERVIEW -> listOf(Family.MEDIUM, Family.SMALL)
            WidgetKind.ALL -> listOf(Family.EXTRA_LARGE, Family.LARGE, Family.MEDIUM, Family.SMALL)
        }
        val (family, w, h) = widgetFamily(width.toFloat(), height.toFloat(), families)
        val sheet = Sheet(w, h, context.resources.configuration.fontScale, painter::advance)
        sheet.draw(context, state, selection, kind, family, now)
        FrameLayout(context).apply {
            setBackgroundResource(R.drawable.widget_ground)
            clipToOutline = true
            outlineProvider = object : android.view.ViewOutlineProvider() {
                override fun getOutline(view: android.view.View, outline: android.graphics.Outline) =
                    outline.setRoundRect(0, 0, view.width, view.height, 22 * resources.displayMetrics.density)
            }
            addView(painter.remoteViews(sheet, (width - w) / 2, (height - h) / 2).apply(context, this))
        }
    }, Modifier.size(width.dp, height.dp))
}
