package com.sahil.meterkat.wear

import com.sahil.meterkat.domain.AccountName
import java.time.Duration
import java.time.Instant
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/** The slice of the phone's usage data the watch needs. Unknown fields are ignored. */
@Serializable
data class WatchProvider(
    val id: String,
    val name: String,
    val plan: String? = null,
    val status: String,
    val windows: List<WatchWindow> = emptyList(),
    val stale: Boolean = false,
    val sourceIsStale: Boolean = false,
    val account: String? = null,
    /** The phone's `accountKey`: the account's first name, or its computer when it has none. */
    val accountKey: String? = null,
    val sourceClientId: String? = null,
) {
    /** Tells two accounts of one provider apart, and stays the same from one sync to the next. */
    val key: String
        get() = "$id|${accountKey ?: account?.trim()?.lowercase(java.util.Locale.ROOT)?.takeIf { it.isNotEmpty() } ?: sourceClientId.orEmpty()}"
}

@Serializable
data class WatchWindow(
    val id: String,
    val label: String,
    val percent: Double,
    val resetsAt: String? = null,
    val windowSeconds: Long? = null,
) {
    val resetInstant: Instant? get() = resetsAt?.let { runCatching { Instant.parse(it) }.getOrNull() }

    /** Percent used now: 0 once the reset time has passed (the phone's own rule), else 0..100. */
    fun effectivePercent(now: Instant): Double =
        if (resetInstant?.let { it <= now } == true) 0.0 else percent.coerceIn(0.0, 100.0)
}

/** What the phone last sent, with the time the watch got it. */
data class UsageSnapshot(
    val providers: List<WatchProvider>,
    /** When the companion built the snapshot, when the phone said. */
    val generatedAt: Instant?,
    /** When this watch stored it (device clock). */
    val receivedAt: Instant,
)

private val usageJson = Json { ignoreUnknownKeys = true }

fun parseProviders(payload: String?): List<WatchProvider>? =
    payload?.takeIf { it.isNotBlank() }
        ?.let { runCatching { usageJson.decodeFromString<List<WatchProvider>>(it) }.getOrNull() }
        ?.filter { it.status != "not_signed_in" }

/** Which of a provider's several accounts one is, and how it is named. */
class WatchAccount(private val names: List<String?>, private val index: Int) {
    val number = index + 1
    val full = AccountName.full(names, index)

    fun short(limit: Int) = AccountName.short(names, index, limit)

    /** "account 2, second.account@example.com", for TalkBack. */
    val spoken = if (full.lowercase() == "account $number") "account $number" else "account $number, $full"
}

/** Null for a provider's only account, which goes without a name. */
fun accountOf(provider: WatchProvider, all: List<WatchProvider>): WatchAccount? {
    val accounts = all.filter { it.id == provider.id }
    val index = accounts.indexOfFirst { it.key == provider.key }
    return if (accounts.size < 2 || index < 0) null else WatchAccount(accounts.map { it.account }, index)
}

/** Ordering of a provider's windows: the session first, then the week, month and day. */
fun windowRank(id: String) = when {
    id == "five_hour" -> 0
    id.startsWith("five_hour_") -> 1
    id == "weekly" -> 10
    id.startsWith("weekly_") -> 20
    id == "monthly" -> 30
    id == "daily" -> 40
    else -> 50
}

fun shortLabel(window: WatchWindow): String = when (window.id) {
    "five_hour" -> "Session"; "weekly" -> "Week"; "monthly" -> "Month"; "daily" -> "Day"; else -> window.label
}

/** The title for a ring: "5h", "7d", "Mo", "Day", or the first letters of an unusual label. */
fun ringTitle(window: WatchWindow): String = when {
    window.id == "five_hour" -> "5h"
    window.id == "weekly" -> "7d"
    window.id == "monthly" -> "Mo"
    window.id == "daily" -> "Day"
    window.id.startsWith("five_hour_") -> "5h"
    window.id.startsWith("weekly_") -> "7d"
    window.id.startsWith("monthly_") -> "Mo"
    window.id.startsWith("daily_") -> "Day"
    else -> window.label.trim().take(4).ifEmpty { "Use" }
}

/** Wear logos use the same dark-ground palette as the phone. */
fun providerTint(id: String): Int = com.sahil.meterkat.brand.providerLogoArgb(id, dark = true)

/** One limit of one provider: the unit complications and the tile show. */
data class Limit(val provider: WatchProvider, val window: WatchWindow)

object WatchUsageLogic {
    /** Data older than this is shown as old: the phone refreshes far more often when it is reachable. */
    val StaleAfter: Duration = Duration.ofHours(3)

    fun limits(snapshot: UsageSnapshot): List<Limit> =
        snapshot.providers.flatMap { p -> p.windows.map { Limit(p, it) } }

    /** Highest use first; ties keep the session before the week, then the phone's provider order. */
    fun byUse(snapshot: UsageSnapshot, now: Instant): List<Limit> =
        limits(snapshot).withIndex()
            .sortedWith(
                compareByDescending<IndexedValue<Limit>> { it.value.window.effectivePercent(now) }
                    .thenBy { windowRank(it.value.window.id) }
                    .thenBy { it.index },
            )
            .map { it.value }

    fun mostUsed(snapshot: UsageSnapshot, now: Instant): Limit? = byUse(snapshot, now).firstOrNull()

    /** The age of the data, from the companion's timestamp when it has one, else the watch's. */
    fun age(snapshot: UsageSnapshot, now: Instant): Duration =
        Duration.between(snapshot.generatedAt ?: snapshot.receivedAt, now).coerceAtLeast(Duration.ZERO)

    fun isStale(snapshot: UsageSnapshot, now: Instant): Boolean = age(snapshot, now) > StaleAfter

    private fun Limit.cached() = provider.stale || provider.sourceIsStale

    /** "2h 14m", "3d 4h", "12m": the countdown to a reset, rounded down to the minute. */
    fun countdown(seconds: Long): String {
        val minutes = (seconds / 60).coerceAtLeast(0)
        val days = minutes / 1_440
        val hours = minutes % 1_440 / 60
        return when {
            days > 0 -> "${days}d ${hours}h"
            hours > 0 -> "${hours}h ${minutes % 60}m"
            else -> "${maxOf(minutes, 1)}m"
        }
    }

    /** "5m ago", "3h ago", "2d ago". */
    fun ago(age: Duration): String {
        val minutes = age.toMinutes()
        return when {
            minutes < 1 -> "now"
            minutes < 60 -> "${minutes}m ago"
            minutes < 1_440 -> "${minutes / 60}h ago"
            else -> "${minutes / 1_440}d ago"
        }
    }

    // ---- Complications ----

    /** What a complication shows for [limit]. */
    data class ComplicationModel(
        val providerId: String,
        val providerName: String,
        /** 0..100, with the reset applied. */
        val percent: Int,
        /** "32%" */
        val percentText: String,
        /** "5h" for a ring or short text; "old" when the data is stale. */
        val title: String,
        val limitTitle: String,
        /** When the limit resets, if it is still ahead. */
        val resetAt: Instant?,
        /** Data from an offline phone or companion. */
        val stale: Boolean,
        /** Set when the provider has several accounts. */
        val account: WatchAccount? = null,
    ) {
        /** "Claude 5h 32%" or "Claude 5h #2 32%", the part of the long text before the reset. */
        val longLead: String get() = listOfNotNull(providerName, limitTitle, account?.let { "#${it.number}" }, percentText).joinToString(" ")

        /** "5h", "5h #2", or "old": at most the seven characters a short title has room for. */
        val shortTitle: String
            get() = when {
                stale -> "old"
                account == null -> limitTitle.take(7)
                else -> "$limitTitle #${account.number}".takeIf { it.length <= 7 } ?: "#${account.number}"
            }
    }

    /** What a LONG_TEXT complication says. [countdownTo] is set when a live countdown should follow [prefix]. */
    data class LongText(val text: String, val prefix: String?, val countdownTo: Instant?)

    fun complication(snapshot: UsageSnapshot, limit: Limit, now: Instant): ComplicationModel {
        val stale = isStale(snapshot, now) || limit.cached()
        val percent = limit.window.effectivePercent(now).toInt().coerceIn(0, 100)
        val reset = limit.window.resetInstant?.takeIf { it > now }
        return ComplicationModel(
            providerId = limit.provider.id,
            providerName = limit.provider.name,
            percent = percent,
            percentText = "$percent%",
            title = if (stale) "old" else ringTitle(limit.window),
            limitTitle = ringTitle(limit.window),
            resetAt = reset,
            stale = stale,
            account = accountOf(limit.provider, snapshot.providers),
        )
    }

    /** The limit a complication shows, or null with no usable phone data. */
    fun complicationFor(snapshot: UsageSnapshot?, now: Instant): ComplicationModel? {
        snapshot ?: return null
        val limit = mostUsed(snapshot, now) ?: return null
        return complication(snapshot, limit, now)
    }

    /**
     * "Claude 32% · resets 2h 14m". With a live countdown the text carries a counting prefix
     * ("Claude 32% · resets ") and the countdown; stale data says how old it is instead.
     */
    fun longText(model: ComplicationModel, snapshot: UsageSnapshot, now: Instant): LongText = when {
        model.stale -> {
            val text = "${model.longLead} · ${ago(age(snapshot, now))}"
            LongText(text, null, null)
        }
        model.resetAt != null -> {
            val prefix = "${model.longLead} · resets "
            LongText(prefix + countdown(Duration.between(now, model.resetAt).seconds), prefix, model.resetAt)
        }
        else -> LongText("${model.longLead} · reset", null, null)
    }

    // ---- Tile ----

    data class TileRow(
        val providerId: String,
        val providerName: String,
        val limitTitle: String,
        val percent: Int,
        val tint: Int,
        val resetAt: Instant?,
        /** The account's name, when the provider has several. */
        val account: String? = null,
    )

    data class TileModel(val rows: List<TileRow>, val stale: Boolean, val updatedAgo: String)

    /** The tile's rows: the most-used limits, three at most; null with no usable phone data. */
    fun tile(snapshot: UsageSnapshot?, now: Instant, count: Int = 3): TileModel? {
        snapshot ?: return null
        val rows = byUse(snapshot, now).take(count).map { l ->
            TileRow(
                providerId = l.provider.id,
                providerName = l.provider.name,
                limitTitle = ringTitle(l.window),
                percent = l.window.effectivePercent(now).toInt().coerceIn(0, 100),
                tint = providerTint(l.provider.id),
                resetAt = l.window.resetInstant?.takeIf { it > now },
                account = accountOf(l.provider, snapshot.providers)?.short(16),
            )
        }
        if (rows.isEmpty()) return null
        return TileModel(rows, stale = isStale(snapshot, now) || byUse(snapshot, now).take(count).any { it.cached() },
            updatedAgo = ago(age(snapshot, now)))
    }
}
