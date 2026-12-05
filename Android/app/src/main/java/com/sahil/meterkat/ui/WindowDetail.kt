package com.sahil.meterkat.ui

import androidx.compose.foundation.layout.*
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.sahil.meterkat.domain.*
import com.sahil.meterkat.model.*
import java.time.Instant
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * One window in full: the number at detail size, the graph with its axes, then the reset, pace
 * against even pace, the forecast and its basis, and freshness. No money or token figures. A
 * pinned Done closes it. Call it inside a `ModalBottomSheet`.
 */
@Composable
fun ColumnScope.WindowDetails(
    provider: ProviderUsage,
    window: UsageWindow,
    prefs: UsagePreferences,
    history: UsageHistory?,
    now: Instant,
    demo: Boolean,
    onDone: () -> Unit,
) {
    val colors = MaterialTheme.meterkat
    val series = history?.series?.firstOrNull { it.provider == provider.identityKey && it.window == window.id }
    val projection = UsageOutlook.projection(provider, window, history, now)
    val reported = window.reportedPercent(now)
    val shown = ShownValue.of(reported, prefs.remaining)
    val cached = provider.stale || provider.sourceIsStale
    SheetBody(onDone) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                ProviderGlyph(provider.id, 16)
                Text(provider.name, style = MaterialTheme.typography.labelLarge, color = colors.ink)
            }
            // Side by side when they fit, stacked when the title is long or the text is large.
            FlowRow(
                Modifier.fillMaxWidth().semantics(mergeDescendants = true) {},
                horizontalArrangement = Arrangement.spacedBy(12.dp, Alignment.Start),
                verticalArrangement = Arrangement.spacedBy(4.dp),
                itemVerticalAlignment = Alignment.Bottom,
            ) {
                Text(
                    window.title,
                    Modifier.semantics { heading() },
                    style = MaterialTheme.typography.headlineLarge,
                    color = colors.ink,
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        percent(shown),
                        Modifier.alignByBaseline(),
                        style = MaterialTheme.typography.displayLarge,
                        color = colors.ink,
                        maxLines = 1,
                    )
                    Text(
                        if (prefs.remaining) "left" else "used",
                        Modifier.alignByBaseline(),
                        style = MaterialTheme.typography.bodyLarge,
                        color = colors.inkSecondary,
                    )
                }
            }
        }
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            UsageChart(
                window,
                series?.points.orEmpty(),
                prefs.remaining,
                Color.Unspecified,
                now,
                Modifier.fillMaxWidth().height(220.dp),
                allowProjection = provider.status == "ok" && !provider.stale && !provider.sourceIsStale,
                predictionData = series?.prediction,
                providerName = provider.name,
                updatedAt = instant(provider.fetchedAt) ?: instant(history?.generatedAt),
            )
            UsageLegend()
        }
        Column(verticalArrangement = Arrangement.spacedBy(20.dp)) {
            Fact("Resets", resetFact(window, now))
            val pace = paceFact(window, prefs.remaining, now)
            Fact("Pace", pace.first, pace.second)
            val forecast = forecastFact(projection, window, now)
            Fact("Forecast", forecast.first, forecast.second)
            Fact(
                "Updated",
                when {
                    demo -> "Sample data, made up for this tour"
                    provider.fetchedAt == null -> "Not yet"
                    cached -> "Cached · ${age(provider.fetchedAt, now)}"
                    else -> age(provider.fetchedAt, now).replaceFirstChar(Char::uppercase)
                },
                if (cached) provider.error else null,
            )
        }
    }
}

/** A label over its value, so the text has the full width at every size. */
@Composable
private fun Fact(label: String, value: String, detail: String? = null) {
    val colors = MaterialTheme.meterkat
    Column(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(2.dp)) {
        MetaText(label)
        Text(value, style = MaterialTheme.typography.bodyLarge, color = colors.ink)
        if (detail != null) MetaText(detail)
    }
}

internal fun resetFact(window: UsageWindow, now: Instant): String {
    val reset = instant(window.resetsAt) ?: return "No reset time reported"
    if (reset <= now) return "This window has reset"
    return UsageFormat.resetLine(reset, now)?.removePrefix("Resets ") ?: ""
}

/** "12 points under even pace", with "Even pace by now: 45% used" under it. */
internal fun paceFact(window: UsageWindow, remaining: Boolean, now: Instant): Pair<String, String?> {
    val elapsed = window.elapsed(now)
    val delta = Pace.delta(window.effectivePercent(now), elapsed)
    if (delta == null || elapsed == null) return "Not known for this window" to null
    val even = ShownValue.of(elapsed * 100, remaining)
    val detail = "Even pace by now: ${percent(even)} ${if (remaining) "left" else "used"}"
    val points = abs(delta).roundToInt()
    return when (Pace.status(window.effectivePercent(now), elapsed)) {
        PaceStatus.Ahead -> "$points points ahead of even pace"
        PaceStatus.Under -> "$points points under even pace"
        else -> "On even pace"
    } to detail
}

/** The prediction in words, and what it was worked out from. */
internal fun forecastFact(projection: Projection?, window: UsageWindow, now: Instant): Pair<String, String?> {
    if (projection == null) return "Not enough history for a forecast yet" to null
    if (window.effectivePercent(now) >= 100) return "Limit reached until the reset" to null
    val runsOut = projection.runsOutAt
    val reset = instant(window.resetsAt)
    val budget = UsageOutlook.budget(window, now)
    if (runsOut != null && reset != null) {
        val detail =
            buildString {
                append(UsageFormat.leadBeforeReset(runsOut, reset).replaceFirstChar(Char::uppercase).replace("before it resets", "before the reset"))
                append(".")
                budget?.let { append(" Staying under ${UsageFormat.budgetSentence(it)} gets you there.") }
                append(" ${projection.basis}.")
            }
        return "Runs out ${UsageFormat.runsOutWhen(runsOut, now, reset)}" to detail
    }
    return "On track for the reset" to
        "About ${percent((100 - projection.projectedAtReset).coerceIn(0.0, 100.0))} may remain. ${projection.basis}."
}
