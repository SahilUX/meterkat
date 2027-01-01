package com.sahil.meterkat.widget

import com.sahil.meterkat.domain.shortAccount
import com.sahil.meterkat.model.ProviderUsage
import com.sahil.meterkat.model.UsageWindow
import com.sahil.meterkat.model.instant
import com.sahil.meterkat.model.providerNames
import com.sahil.meterkat.ui.countdown
import com.sahil.meterkat.ui.percent
import java.time.Duration
import java.time.Instant

// What the widgets say and in which order. Mirrors `Shared/WidgetText.swift`: keep the two the same.

internal const val WIDGET_NOT_PAIRED = "Open Meterkat to pair with your computer"
internal const val WIDGET_TURNED_OFF = "Turned off in Meterkat"

internal const val WIDGET_ACCOUNT_GONE = "Account not found"

/** Every limit a provider reports: 5-hour, weekly, per-model weekly, monthly, daily, credit, then anything newer. */
internal fun widgetWindows(provider: ProviderUsage): List<UsageWindow> = provider.windows.sortedBy(::widgetRank)

/** The limit that stands for a provider: its session limit, or the first in display order. */
internal fun widgetHeadline(provider: ProviderUsage): UsageWindow? =
    widgetWindows(provider).let { ordered -> ordered.firstOrNull { it.kind == "session" } ?: ordered.firstOrNull() }

private fun widgetRank(window: UsageWindow): Int =
    when {
        window.id == "five_hour" -> 0
        window.id.startsWith("five_hour_") -> 1
        window.id == "weekly" -> 10
        window.id.startsWith("weekly_") -> 20
        window.id == "monthly" -> 30
        window.id.startsWith("monthly_") -> 31
        window.id == "daily" -> 40
        window.id.startsWith("daily_") -> 41
        window.id == "key_limit" -> 50
        window.kind == "model" -> 20
        else -> 60
    }

/** A limit that must not be hidden. */
internal fun widgetUrgent(window: UsageWindow, now: Instant) = window.effectivePercent(now) >= 90

/**
 * The limit shown where a provider has room for one: its headline, or the highest one at 90% or more.
 */
internal fun widgetFace(provider: ProviderUsage, now: Instant): UsageWindow? {
    val headline = widgetHeadline(provider) ?: return null
    val worst = widgetWindows(provider).filter { widgetUrgent(it, now) }.maxByOrNull { it.effectivePercent(now) } ?: return headline
    return if (worst.effectivePercent(now) > headline.effectivePercent(now)) worst else headline
}

/**
 * The [count] of [items] there is room for. An [urgent] one that would be hidden takes the place of the
 * last shown one that isn't; the order stays. `WidgetText.rows` in Shared.
 */
internal fun <T> widgetRows(items: List<T>, count: Int, urgent: (T) -> Boolean): List<T> {
    val shown = items.indices.take(count).toMutableList()
    for (index in items.indices.drop(count)) {
        if (!urgent(items[index])) continue
        val out = shown.indexOfLast { !urgent(items[it]) }
        if (out < 0) break
        shown.removeAt(out)
        shown += index
    }
    return shown.sorted().map { items[it] }
}

/** "5-hour limit", "Weekly limit", "Fable weekly": the limit's name without its provider. */
internal fun widgetWindowName(window: UsageWindow, providerId: String?): String {
    val label = window.label
    return widgetFixedName(window.id) ?: when {
        window.id.startsWith("five_hour_") -> "$label session"
        window.kind == "model" || window.id.startsWith("weekly_") -> when {
            window.id.startsWith("daily_") -> "$label daily"
            window.id.startsWith("monthly_") -> "$label monthly"
            window.id.startsWith("window_") -> label
            else -> "$label weekly"
        }
        window.id.startsWith("window_") && label.isNotEmpty() -> "$label limit"
        else -> label
    }.ifBlank { widgetShortLabel(window) }
}

internal fun widgetSelectedLimitName(provider: ProviderUsage, id: String?, savedName: String?): String? =
    provider.widgetWindow(id)?.let { widgetWindowName(it, provider.id) } ?: savedName ?: id?.let(::widgetFixedName)

/** The name of a limit whose id alone says what it is, or null. */
internal fun widgetFixedName(id: String): String? =
    when (id) {
        "five_hour" -> "5-hour limit"
        "weekly" -> "Weekly limit"
        "weekly_fable" -> "Fable weekly"
        "monthly" -> "Monthly limit"
        "daily" -> "Daily limit"
        "key_limit" -> "Key credit limit"
        else -> null
    }

/** "Week", "Fable" or "2.5 Pro": a row's label, without the words its widget already implies. */
internal fun widgetShortLabel(window: UsageWindow): String =
    when (window.id) {
        "five_hour" -> "5h"
        "weekly" -> "Week"
        "monthly" -> "Month"
        "daily" -> "Day"
        "key_limit" -> "Key limit"
        else -> {
            val words = window.label.split(' ').filter { it.isNotEmpty() }
            val name = words.dropWhile { it.lowercase() in impliedWords }.ifEmpty { words.takeLast(1) }.joinToString(" ")
            name.ifEmpty { window.id }.replaceFirstChar { it.uppercase() }
        }
    }

private val impliedWords =
    providerNames.values.map { it.lowercase() }.toSet() + setOf("5-hour", "daily", "weekly", "monthly")

/** "5h", "Wk", "Fable", "Mo": the shortest name that still tells limits apart. */
internal fun widgetTinyLabel(window: UsageWindow): String {
    when (window.id) {
        "five_hour" -> return "5h"
        "weekly" -> return "Wk"
        "monthly" -> return "Mo"
        "daily" -> return "Day"
        "key_limit" -> return "Key"
    }
    length.matchEntire(window.label.substringAfterLast(' '))?.let { return it.groupValues[1] + it.groupValues[2].first() }
    val words = widgetShortLabel(window).split(' ', '-', '_').filter { it.isNotEmpty() }
    val word = words.lastOrNull { it.any(Char::isLetter) } ?: words.lastOrNull() ?: window.label
    return (if (word.length <= 6) word else word.take(5)).replaceFirstChar(Char::uppercase)
}

private val length = Regex("""(\d+(?:\.\d+)?)-(second|minute|hour|day)""")

/** "2d 18h", "Reset" once it has passed, or "—" when the provider names no reset. */
internal fun widgetCountdown(window: UsageWindow, now: Instant): String {
    val reset = instant(window.resetsAt) ?: return "—"
    return if (reset <= now) "Reset" else widgetTime(reset, now)
}

/** "2d 18h", and "1m" for the last minute: the app's "less than a minute" is too wide here. */
private fun widgetTime(reset: Instant, now: Instant) = countdown(maxOf(reset, now.plusSeconds(60)), now)

/** "Resets in 2d 18h", "Reset" or "No reset time". */
internal fun widgetReset(window: UsageWindow, now: Instant): String {
    val reset = instant(window.resetsAt) ?: return "No reset time"
    return if (reset <= now) "Reset" else "Resets in ${widgetTime(reset, now)}"
}

/** "42%" used, which can pass 100, or "58%" left, which never drops below 0. */
internal fun widgetValue(window: UsageWindow, remaining: Boolean, now: Instant): String {
    val used = window.reportedPercent(now)
    return percent(if (remaining) (100 - used).coerceAtLeast(0.0) else used)
}

/** "ChatGPT", "OpenCode", "Copilot": what one-line rows call a provider. `ProviderID.displayName` in Shared. */
internal fun widgetShortName(provider: ProviderUsage) = providerNames[provider.id] ?: provider.name

/** What stands beside the logo in a row: the account when the provider has several, else the provider. */
internal fun widgetRowName(provider: ProviderUsage, limit: Int) = provider.shortAccount(limit) ?: widgetShortName(provider)

/** The same where there is no logo: "ChatGPT · work". */
internal fun widgetWholeName(provider: ProviderUsage) =
    listOfNotNull(widgetShortName(provider), provider.shortAccount(14)).joinToString(" · ")

/** The entry for a saved choice, `openai|work`, that no computer reports any more. Null when the provider isn't known. */
internal fun widgetMissing(key: String): ProviderUsage? {
    val id = key.substringBefore('|')
    val name = providerNames[id] ?: return null
    val account = key.substringAfter('|', "").takeIf { it.isNotEmpty() && !it.startsWith("unknown") }
    return ProviderUsage(id, name, account = account, status = "ok", accountPeers = account?.let { listOf(it) }, accountPosition = 0)
}

/** Why a provider has no limits to show. */
internal fun widgetUnavailable(provider: ProviderUsage): String =
    when {
        provider.status == "not_signed_in" -> "Not signed in"
        provider.status == "no_plan" -> "No plan limits"
        provider.status != "ok" && provider.windows.isEmpty() -> provider.error ?: "Error"
        else -> "Not on this plan"
    }

/** The signed-in accounts, each provider's together, the providers without limits last. */
internal fun widgetProviders(providers: List<ProviderUsage>): List<ProviderUsage> {
    val withLimits = providers.filter { it.windows.isNotEmpty() }.map { it.id }.toSet()
    return providers.filter { it.status != "not_signed_in" }.sortedBy { it.id !in withLimits }
}

/** The provider and limit closest to running out, the first on a tie. [limit] picks the one that counts for a provider. */
internal fun widgetLead(providers: List<ProviderUsage>, now: Instant,
    limit: (ProviderUsage) -> UsageWindow? = ::widgetHeadline): Pair<ProviderUsage, UsageWindow>? =
    providers.mapNotNull { provider -> limit(provider)?.let { provider to it } }
        .maxByOrNull { it.second.effectivePercent(now) }

/** "Cached · 5 min ago". */
internal fun widgetCacheAge(since: Instant?, now: Instant): String {
    val minutes = Duration.between(since ?: return "Cached", now).toMinutes().coerceAtLeast(0)
    return when {
        minutes < 1 -> "Cached · just now"
        minutes < 60 -> "Cached · $minutes min ago"
        minutes < 1440 -> "Cached · ${minutes / 60} hr ago"
        else -> "Cached · ${minutes / 1440} d ago"
    }
}

/** When a provider with limits was read, and whether that reading is old. */
internal data class WidgetReading(val provider: String, val time: Instant?, val old: Boolean)

/** "Cached · 5 min ago", "Claude cached · 5 min ago" or "2 cached · up to 5 min ago"; null when all [readings] are fresh. */
internal fun widgetCacheLine(readings: List<WidgetReading>, now: Instant): String? {
    val cached = readings.filter { it.old }
    if (cached.isEmpty()) return null
    val times = cached.mapNotNull { it.time }
    var line = widgetCacheAge(times.minOrNull(), now)
    if (line != widgetCacheAge(times.maxOrNull(), now)) line = line.replace(" · ", " · up to ")
    if (cached.size == readings.size) return line
    val who = cached.singleOrNull()?.provider?.takeIf { it.length <= 14 } ?: cached.size.toString()
    return who + " c" + line.drop(1)
}
