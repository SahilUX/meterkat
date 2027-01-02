package com.sahil.meterkat.domain

import com.sahil.meterkat.model.*
import java.time.Instant
import kotlin.math.max

private class Present(val provider: String, val identity: String, val computer: String, val labels: List<Pair<String, String>>)

private fun lower(name: String?) = name?.trim()?.lowercase(java.util.Locale.ROOT).orEmpty()

/** An unnamed account's key has always been its computer's, so that is its name here. */
private fun unnamed(client: String) = "unknown@$client"

/** The clients' entries with `account`, `accountKey` and `accountNames` set on each that has an `accountIdentity`, and the names to keep. */
fun AccountNames.name(clients: List<ClientRecord>): Pair<List<Pair<ClientRecord, List<ProviderUsage>>>, AccountNames> {
    val reported = clients.flatMap { c -> c.snapshot?.providers.orEmpty().filter { it.status != "not_signed_in" }.map { c to it } }
    val present = reported.filter { it.second.accountIdentity != null }.groupBy { (_, p) -> p.id to p.accountIdentity.orEmpty() }
        .map { (key, rows) -> Present(key.first, key.second, rows[0].first.name, rows.map { (c, p) -> c.id to p.account?.trim().orEmpty() }) }
    // The first account is "default" or, as the only one, nameless.
    fun label(name: String) = lower(name).takeUnless { it == "default" }.orEmpty()
    // A computer that now uses a label for another account had its key replaced: the name moves with it.
    val kept = accounts.filterNot { old ->
        present.none { it.provider == old.provider && it.identity == old.identity } &&
            present.any { new ->
                new.provider == old.provider && new.labels.any { (client, name) -> old.labels[client] == label(name) }
            }
    }.toMutableList()
    val shown = mutableMapOf<Pair<String, String>, String?>()
    for (account in present) {
        val found = kept.indexOfFirst { it.provider == account.provider && it.identity == account.identity }
        val index = if (found >= 0) found else kept.size
        val labels = account.labels.associate { (client, name) -> client to label(name) }
        if (found < 0) kept += AccountNames.Account(account.provider, account.identity, labels, emptyList())
        else kept[index] = kept[index].copy(labels = labels)
        fun claim(name: String): Boolean {
            val wanted = name.lowercase(java.util.Locale.ROOT)
            if (wanted in kept[index].names) return true
            if (kept.any { it.provider == account.provider && wanted in it.names }) return false
            kept[index] = kept[index].copy(names = kept[index].names + wanted)
            return true
        }
        val given = account.labels.map { it.second }.filter { it.isNotEmpty() }
        val own = given.firstOrNull { !it.equals("default", ignoreCase = true) } ?: given.firstOrNull()
        var name = own
        // Until a second account was added, this one had no name.
        labels.filterValues { it.isEmpty() }.keys.forEach { claim(unnamed(it)) }
        if (own == null) {
            // Only one account of a provider can go without a name.
            if (kept[index].names.isEmpty() || present.first { it.provider == account.provider && it.labels.all { label -> label.second.isEmpty() } } !== account)
                name = account.computer
        }
        if (name != null) {
            val base = if (own == null) account.computer else "$own (${account.computer})"
            var number = 1
            while (!claim(name!!)) {
                name = if (number == 1 && own != null) base else "$base ${maxOf(number, 2)}"
                number++
            }
        }
        account.labels.forEach { (client, label) -> claim(label.ifEmpty { unnamed(client) }) }
        shown[account.provider to account.identity] = name
    }
    val named = clients.map { c ->
        c to c.snapshot?.providers.orEmpty().map { p ->
            val account = kept.find { it.provider == p.id && it.identity == p.accountIdentity }
            // An older computer doesn't say which account its label means, so it isn't taken for another's.
            val taken = p.accountIdentity == null && !p.account.isNullOrBlank() &&
                kept.any { it.provider == p.id && lower(p.account) in it.names && (it.provider to it.identity) in shown }
            if (taken) p.copy(account = "${p.account?.trim()} (${c.name})", reportedAccount = p.account)
            else if (account == null || (p.id to account.identity) !in shown) p
            else p.copy(account = shown[p.id to account.identity], reportedAccount = p.account, accountKey = account.names.first(), accountNames = account.names)
        }
    }
    return named to AccountNames(kept)
}

object ClientMerge {
    fun merge(
        clients: List<ClientRecord>,
        preferences: UsagePreferences,
        loading: Boolean = false,
        onboardingDone: Boolean = true,
        accountNames: AccountNames = AccountNames(),
    ): MeterkatState {
        val (named, names) = accountNames.name(clients)
        val accounts =
            named
                .flatMap { it.second }
                .groupBy { it.id }
                .mapValues { (_, ps) -> ps.filter { !it.account.isNullOrBlank() }.distinctBy { it.identityKey } }
        val candidates = named.flatMap { (c, reported) ->
            reported.map { p ->
                val only = accounts[p.id]?.singleOrNull()
                    ?.takeIf { p.account.isNullOrBlank() && p.accountIdentity == null && p.status != "not_signed_in" }
                p.copy(
                    account = if (only?.accountIdentity != null) only.account else lower(only?.account).ifEmpty { p.account?.takeIf(String::isNotBlank) },
                    accountKey = p.accountKey ?: only?.accountKey,
                    accountNames = p.accountNames.ifEmpty { only?.accountNames.orEmpty() },
                    accountIsAssumed = only != null,
                    sourceClientId = c.id,
                    sourceClientName = c.name,
                    sourceIsStale = c.error != null,
                )
            }
        }
        fun score(p: ProviderUsage) =
            (if (p.status == "ok") 4 else 0) +
                (if (p.stale) 0 else 2) +
                (if (p.sourceIsStale) 0 else 1)
        val grouped = candidates.groupBy { it.identityKey }
        val providers =
            grouped.values
                .map { ps ->
                    val selected = ps.maxBy(::score)
                    selected.copy(
                        apiCost = ps.mapNotNull { it.apiCost }.reduceOrNull(::addCost),
                        breakdown =
                            ps.mapNotNull { it.breakdown }
                                .maxByOrNull { instant(it.asOf) ?: Instant.MIN }
                                ?: selected.breakdown,
                    )
                }
                .filter { p ->
                    p.status != "not_signed_in" ||
                        candidates.none { it.id == p.id && it.status != "not_signed_in" }
                }
                .sortedBy {
                    providerNames.keys.indexOf(it.id).let { n -> if (n < 0) Int.MAX_VALUE else n }
                }
        val series = providers.flatMap { p ->
            clients
                .firstOrNull { it.id == p.sourceClientId }
                ?.history
                ?.let { it.series + it.accountSeries }
                .orEmpty()
                .filter {
                    it.provider == p.id &&
                        // An older companion has one account and doesn't name it.
                        (it.account == null ||
                            it.account.trim().equals((p.reportedAccount ?: p.account)?.trim(), ignoreCase = true)) &&
                        p.windows.any { w ->
                            w.id == it.window && instant(w.resetsAt) == instant(it.resetsAt)
                        }
                }
                .map { it.copy(provider = p.identityKey) }
        }
        val generated =
            clients
                .mapNotNull { it.snapshot?.generatedAt }
                .maxByOrNull { instant(it) ?: Instant.MIN }
        return MeterkatState(
            clients,
            providers,
            generated?.let { UsageHistory(it, series) },
            preferences,
            loading,
            clients
                .mapNotNull { c -> c.error?.let { "${c.name}: $it" } }
                .takeIf { it.isNotEmpty() }
                ?.joinToString("\n"),
            generated,
            onboardingDone = onboardingDone,
            accountNames = names,
        )
    }

    private fun sum(a: Long?, b: Long?): Long? =
        if (a == null && b == null) null else (a ?: 0) + (b ?: 0)

    fun addPeriod(a: CostPeriod, b: CostPeriod): CostPeriod =
        CostPeriod(
            a.usd + b.usd,
            sum(a.tokens, b.tokens),
            sum(a.input, b.input),
            sum(a.output, b.output),
            sum(a.cacheRead, b.cacheRead),
            sum(a.cacheWrite, b.cacheWrite),
            a.priced + b.priced,
            a.unpriced + b.unpriced,
            if (a.models == null && b.models == null) null
            else
                (a.models.orEmpty() + b.models.orEmpty())
                    .groupBy { it.model }
                    .map { (model, rows) ->
                        ModelTokens(
                            model,
                            rows.sumOf { it.tokens },
                            rows.mapNotNull { it.usd }.takeIf { it.isNotEmpty() }?.sum(),
                        )
                    }
                    .sortedByDescending { it.tokens },
        )

    fun addCost(a: ApiCost, b: ApiCost): ApiCost =
        ApiCost(
            a.weekUSD + b.weekUSD,
            a.monthUSD + b.monthUSD,
            sum(a.weekTokens, b.weekTokens),
            sum(a.monthTokens, b.monthTokens),
            a.priced + b.priced,
            a.unpriced + b.unpriced,
            listOfNotNull(a.since, b.since).minOrNull(),
            listOfNotNull(a.estimatedThrough, b.estimatedThrough).maxOrNull(),
            if (a.periods == null || b.periods == null) null
            else
                (a.periods.keys + b.periods.keys).associateWith { key ->
                    val x = a.periods[key]
                    val y = b.periods[key]
                    if (x != null && y != null) addPeriod(x, y) else x ?: y!!
                },
            a.machines + b.machines,
        )
}

data class Projection(
    val ratePerHour: Double,
    val projectedAtReset: Double,
    val runsOutAt: Instant?,
    val basis: String,
)

object UsageProjection {
    fun from(data: com.sahil.meterkat.model.UsagePredictionData, window: UsageWindow, now: Instant): Projection? {
        if (instant(window.resetsAt)?.let { it > now } != true) return null
        return Projection(data.ratePerHour, data.projectedAtReset, data.runsOutAt?.let(::instant),
            basisText(data.trendMinutes.takeIf { data.basis == "recent_trend" }, data.cycleStartedAt != null))
    }

    private fun basisText(trendMinutes: Double?, refilled: Boolean): String =
        when {
            trendMinutes != null -> "Recent ${trendMinutes.toInt()} min trend"
            refilled -> "Average since the limit was refilled"
            else -> "Average since this window started"
        }

    /**
     * Percent points: a fall this big between two readings is a refill, a smaller one a provider's
     * correction. A fall to 0 always is. The companion's `last_reset_index` has the same rule.
     */
    private const val REFILL_DROP = 5.0

    private fun isRefill(before: Double, after: Double) =
        before > after && (after <= 0 || before - after >= REFILL_DROP)

    /**
     * The readings without the falls that one later step takes back: the CLI switched to another
     * account and back, or one bad reading. The companion's `without_dips` has the same rule.
     */
    private fun withoutDips(points: List<List<Double>>): List<List<Double>> {
        val kept = mutableListOf<List<Double>>()
        var index = 0
        while (index < points.size) {
            val level = kept.lastOrNull()?.get(1)
            if (level != null && isRefill(level, points[index][1])) {
                val fall = level - points[index][1]
                index =
                    (index + 1..points.lastIndex).firstOrNull {
                        val percent = points[it][1]
                        kotlin.math.abs(percent - level) < REFILL_DROP && (percent - points[it - 1][1]) * 2 >= fall
                    } ?: index
            }
            kept += points[index]
            index++
        }
        return kept
    }

    fun make(window: UsageWindow, points: List<List<Double>>, now: Instant): Projection? {
        val reset = instant(window.resetsAt)?.takeIf { it > now } ?: return null
        val seconds = window.windowSeconds?.takeIf { it > 0 } ?: return null
        val start = reset.minusSeconds(seconds)
        val trendMinutes = seconds / 60.0 * 0.05
        val minSpan = trendMinutes * 60 * 0.25
        val cycle =
            points
                .filter {
                    it.size >= 2 &&
                        it[0].isFinite() &&
                        it[1].isFinite() &&
                        it[0] >= start.epochSecond &&
                        it[0] <= now.epochSecond
                }
                .sortedBy { it[0] }
                .let(::withoutDips)
        val first = (1..cycle.lastIndex).lastOrNull { isRefill(cycle[it - 1][1], cycle[it][1]) }
        // The refill came after the last reading before the fall. A refill can be partial, or go
        // unseen for hours, so what the first reading after it shows isn't counted as use.
        val refilledAt = first?.let { cycle[it - 1][0] }
        val base = first?.let { cycle[it][1] } ?: 0.0
        val elapsed = now.epochSecond - (refilledAt ?: start.epochSecond.toDouble())
        if (elapsed <= 0) return null
        val recent = cycle.drop(first ?: 0).filter { it[0] >= now.epochSecond - trendMinutes * 60 }
        val useTrend = recent.size >= 2 && recent.last()[0] - recent.first()[0] >= minSpan
        val current = window.effectivePercent(now)
        val rate =
            if (useTrend) {
                val mx = recent.map { it[0] }.average()
                val my = recent.map { it[1] }.average()
                val variance = recent.sumOf { (it[0] - mx) * (it[0] - mx) }
                if (variance > 0) recent.sumOf { (it[0] - mx) * (it[1] - my) } / variance else 0.0
            } else (current - base) / elapsed
        val positive = max(0.0, rate)
        val remaining = reset.epochSecond - now.epochSecond
        val exhaustion =
            if (current < 100 && positive > 0 && (100 - current) / positive < remaining)
                now.plusSeconds(((100 - current) / positive).toLong())
            else null
        return Projection(
            positive * 3600,
            current + positive * remaining,
            exhaustion,
            basisText(
                minOf(trendMinutes, if (refilledAt == null) trendMinutes else elapsed / 60)
                    .takeIf { useTrend },
                refilledAt != null,
            ),
        )
    }
}

/** Where usage stands against an even spend through the window. */
enum class PaceStatus {
    Ahead,
    Under,
    On,
}

object Pace {
    /** Points of difference below which usage still counts as "on even pace". */
    const val THRESHOLD = 5.0

    /** Used percent minus the share of the window that has passed, in points. Null without timing. */
    fun delta(used: Double, elapsed: Double?): Double? = elapsed?.let { used - it * 100 }

    fun status(used: Double, elapsed: Double?): PaceStatus? =
        delta(used, elapsed)?.let {
            when {
                it > THRESHOLD -> PaceStatus.Ahead
                it < -THRESHOLD -> PaceStatus.Under
                else -> PaceStatus.On
            }
        }
}

/** What to spend to make a limit last: [points] per day for long windows, per hour for short ones. */
data class Budget(val points: Double, val perDay: Boolean)

/** A limit that its projection says will run out before it resets. */
data class NextLimit(
    val provider: ProviderUsage,
    val window: UsageWindow,
    val projection: Projection,
    val runsOutAt: Instant,
    val resetsAt: Instant,
)

object UsageOutlook {
    /**
     * Prediction for one window, from the companion's own figures when it sent them and from the
     * recorded history otherwise. Null for saved or failed data and for windows without a reset.
     */
    fun projection(
        provider: ProviderUsage,
        window: UsageWindow,
        history: UsageHistory?,
        now: Instant,
    ): Projection? {
        if (provider.status != "ok" || provider.stale || provider.sourceIsStale) return null
        val series =
            history?.series?.firstOrNull {
                it.provider == provider.identityKey && it.window == window.id
            }
        return series?.prediction?.let { UsageProjection.from(it, window, now) }
            ?: UsageProjection.make(window, series?.points.orEmpty(), now)
    }

    /**
     * The usage to stay under per day (or hour) from now until the reset to reach it. Hourly for
     * windows up to two days (the 5-hour session) and for the last day of any window, where a
     * per-day figure would overstate what is left. Null when the limit is reached or has reset.
     */
    fun budget(window: UsageWindow, now: Instant): Budget? {
        val reset = instant(window.resetsAt)?.takeIf { it > now } ?: return null
        val seconds = reset.epochSecond - now.epochSecond
        val current = window.effectivePercent(now)
        if (current >= 100 || seconds <= 0) return null
        val length = window.windowSeconds?.takeIf { it > 0 } ?: seconds
        val perDay = length > 2 * 86_400 && seconds >= 86_400
        return Budget((100 - current) / (seconds / (if (perDay) 86_400.0 else 3_600.0)), perDay)
    }

    /** The window that runs out first, among those of [providers] projected to run out. */
    fun nextLimit(providers: List<ProviderUsage>, history: UsageHistory?, now: Instant): NextLimit? =
        providers
            .flatMap { provider ->
                provider.windows.mapNotNull { window ->
                    val projection = projection(provider, window, history, now) ?: return@mapNotNull null
                    val runsOut = projection.runsOutAt ?: return@mapNotNull null
                    val reset = instant(window.resetsAt) ?: return@mapNotNull null
                    NextLimit(provider, window, projection, runsOut, reset)
                }
            }
            .minByOrNull { it.runsOutAt }
}
