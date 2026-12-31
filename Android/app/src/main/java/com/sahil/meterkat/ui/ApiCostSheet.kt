package com.sahil.meterkat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.sahil.meterkat.model.*
import java.util.Locale

/**
 * The body of a bottom sheet: a scrolling column with a pinned Done button under it. Call it
 * inside a `ModalBottomSheet`.
 */
@Composable
fun ColumnScope.SheetBody(done: () -> Unit, content: @Composable ColumnScope.() -> Unit) =
    SheetFrame(footer = { PrimaryButton("Done", done) }, content = content)

/** A sheet's scrolling [content] with a pinned [footer] (its buttons) under it. */
@Composable
fun ColumnScope.SheetFrame(footer: @Composable ColumnScope.() -> Unit, content: @Composable ColumnScope.() -> Unit) {
    Column(
        Modifier.weight(1f, fill = false)
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 20.dp)
            .padding(top = 8.dp, bottom = 16.dp),
        verticalArrangement = Arrangement.spacedBy(24.dp),
        content = content,
    )
    Column(
        Modifier.fillMaxWidth()
            .background(MaterialTheme.meterkat.raised)
            .padding(horizontal = 20.dp)
            .padding(top = 8.dp, bottom = 8.dp)
            .navigationBarsPadding(),
        horizontalAlignment = Alignment.CenterHorizontally,
        content = footer,
    )
}

private val ranges = listOf("day" to "24h", "week" to "7d", "month" to "30d", "all" to "All")

private fun rangeWords(range: String) =
    when (range) {
        "day" -> "Last 24 hours"
        "week" -> "Last 7 days"
        "month" -> "Last 30 days"
        else -> "All time"
    }

private fun usd(value: Double) = String.format(Locale.US, "$%,.2f", value)

/**
 * One provider account's API costs and tokens: what its CLI use would cost at standard API
 * rates, token counts and the split by product. The range switch lives only here. The figures are
 * estimates, not a bill, and the sheet says so.
 */
@Composable
fun ColumnScope.ApiCostSheet(provider: ProviderUsage, done: () -> Unit) {
    val colors = MaterialTheme.meterkat
    var range by rememberSaveable(provider.identityKey) { mutableStateOf("week") }
    SheetBody(done) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                ProviderGlyph(provider.id, 16)
                Text(provider.name, style = MaterialTheme.typography.labelLarge, color = colors.ink)
            }
            Text(
                "API costs and tokens",
                Modifier.semantics { heading() },
                style = MaterialTheme.typography.headlineLarge,
                color = colors.ink,
            )
            Text(
                "Estimates at standard API rates, worked out from the CLI logs on your computers. They aren't what you were billed.",
                style = MaterialTheme.typography.bodyLarge,
                color = colors.ink,
            )
        }
        provider.apiCost?.let { cost ->
            Segmented(ranges.map { it.first to it.second }, range, { range = it })
            val period = period(cost, range)
            if (period == null) Text("No totals for this range.", style = MaterialTheme.typography.bodyLarge, color = colors.ink)
            else {
                CostSection(cost, period, range)
                TokenSection(cost, period, range)
                if (provider.id == "openai") {
                    Text(
                        "On Plus, Pro and Business, some ChatGPT use counts toward the same limits as Codex. These estimates count only Codex on your computers, so your limits can move more than they show.",
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.inkSecondary,
                    )
                }
            }
        }
        provider.breakdown?.let { ProductSection(it, provider) }
    }
}

/** The totals for [range]: the companion's own period when it sent one, else the week or month. */
internal fun period(cost: ApiCost, range: String): CostPeriod? =
    cost.periods?.get(range)
        ?: when (range) {
            "week" -> CostPeriod(cost.weekUSD, cost.weekTokens, priced = cost.priced, unpriced = cost.unpriced)
            "month" -> CostPeriod(cost.monthUSD, cost.monthTokens, priced = cost.priced, unpriced = cost.unpriced)
            else -> null
        }

@Composable
private fun SheetHeading(text: String) {
    Text(
        text,
        Modifier.semantics { heading() },
        style = MaterialTheme.typography.titleLarge,
        color = MaterialTheme.meterkat.ink,
    )
}

@Composable
private fun Rows(rows: List<Pair<String, String>>) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        rows.forEach { (label, value) ->
            Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(label, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.meterkat.ink)
                Text(value, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.meterkat.ink)
            }
        }
    }
}

@Composable
private fun CostSection(cost: ApiCost, period: CostPeriod, range: String) {
    val colors = MaterialTheme.meterkat
    Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
        SheetHeading("Cost at API rates")
        Column(Modifier.semantics(mergeDescendants = true) {}) {
            Text(
                if (period.priced > 0 || period.usd > 0) usd(period.usd) else "—",
                style = MaterialTheme.typography.displayMedium,
                color = colors.ink,
            )
            MetaText("Estimated · ${rangeWords(range)}")
        }
        val priced = period.models.orEmpty().filter { (it.usd ?: 0.0) > 0 }.sortedByDescending { it.usd ?: 0.0 }
        if (priced.isNotEmpty()) Rows(priced.take(5).map { it.model to usd(it.usd ?: 0.0) })
        MetaText(
            buildString {
                append(if (cost.machines > 1) "CLI tokens from ${cost.machines} computers" else "Local CLI tokens")
                append(", priced at standard API rates.")
                if (period.unpriced > 0) append(" ${period.unpriced} requests use models without listed prices.")
            }
        )
    }
}

@Composable
private fun TokenSection(cost: ApiCost, period: CostPeriod, range: String) {
    val colors = MaterialTheme.meterkat
    Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
        SheetHeading("Tokens")
        val tokens = period.tokens
        if (tokens == null) {
            MetaText("Meterkat on this computer doesn't report token counts for ${rangeWords(range).replaceFirstChar { it.lowercase() }}.")
            return@Column
        }
        Column(Modifier.semantics(mergeDescendants = true) {}) {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(compact(tokens), Modifier.alignByBaseline(), style = MaterialTheme.typography.displayMedium, color = colors.ink)
                Text("tokens", Modifier.alignByBaseline(), style = MaterialTheme.typography.bodyLarge, color = colors.inkSecondary)
            }
            MetaText(rangeWords(range))
        }
        val kinds =
            listOfNotNull(
                period.input?.let { "Input" to it },
                period.output?.let { "Output" to it },
                period.cacheRead?.let { "Cache read" to it },
                period.cacheWrite?.let { "Cache write" to it },
            )
        if (kinds.isNotEmpty())
            Rows(kinds.map { (label, value) -> label to "${compact(value)}${if (tokens > 0) " · ${percent(value * 100.0 / tokens)}" else ""}" })
        val models = period.models.orEmpty().sortedByDescending { it.tokens }.take(5)
        if (models.isNotEmpty()) {
            Text("By model", style = MaterialTheme.typography.labelLarge, color = colors.ink)
            Rows(models.map { it.model to compact(it.tokens) })
        }
        MetaText(
            if (cost.machines > 1) "Summed across ${cost.machines} computers." else "From this account's local CLI logs."
        )
    }
}

@Composable
private fun ProductSection(breakdown: UsageBreakdown, provider: ProviderUsage) {
    val shares = breakdown.rows.filter { Math.round(it.percent) > 0 }.sortedByDescending { it.percent }
    if (shares.isEmpty()) return
    val window = provider.windows.firstOrNull { it.id == breakdown.window }
    Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
        SheetHeading("Usage by product")
        Rows(shares.map { it.label to percent(it.percent) })
        MetaText(
            "How the ${window?.title?.let { com.sahil.meterkat.domain.ChartSummary.windowName(it) } ?: "plan"}'s usage so far splits across products. The shares add up to what you've used, not to your limit."
        )
    }
}
