package com.sahil.meterkat.background

import com.sahil.meterkat.domain.ProviderList
import com.sahil.meterkat.model.MeterkatState
import com.sahil.meterkat.model.ProviderPreferences
import com.sahil.meterkat.model.ProviderUsage
import com.sahil.meterkat.model.UsageWindow
import com.sahil.meterkat.model.instant
import java.time.Instant
import java.util.Base64
import kotlin.math.abs

/**
 * Which alerts to post, keep and clear. No system calls, so JVM tests can check it. The iPhone's
 * `AlertRules` follows the same rules.
 *
 * Each delivered limit alert has a [FiredLimit]. It ends with its cycle, or early when a newer
 * reading of the same account or computer is clearly below the threshold. A warning stays while it
 * has a live entry.
 */
internal object AlertRules {
    private const val PREFIX = "v1"
    const val LIMIT_TAG = "meterkat.limit."
    /** Reset reminders posted by 2.11.0 and earlier, one per window. */
    const val OLD_RESET_TAG = "meterkat.reset.notification."
    const val ACCOUNT_RESET_TAG = "meterkat.reset.account."
    private const val RESET_FIRED = "reset_fired."
    private const val NAMELESS = "="
    /** Reset times jitter between fetches. Within this many seconds they are the same cycle. */
    const val CYCLE_TOLERANCE = 300L
    /**
     * Usage must fall this many points below the threshold to count as a refill. A smaller dip
     * keeps the warning, so usage hovering around the threshold doesn't alert again.
     */
    const val REFILL_MARGIN = 5.0
    /** The end of a warning without a usable reset time, and of an entry no reading has confirmed since. */
    const val MAXIMUM_AGE = 31L * 86_400

    /** A limit alert already delivered. While it is live, the window doesn't alert again. */
    data class FiredLimit(
        val identity: String,
        val window: String,
        /** The cycle's reset time, or 0 when unknown. */
        val epoch: Long,
        val threshold: Int,
        /** The computer whose reading raised or last confirmed it. Null in entries from 2.11.0 and earlier. */
        val computer: String? = null,
        /** When the newest reading behind it was fetched. Only a newer one can end it early. */
        val asOf: Long? = null,
    ) {
        val providerId: String
            get() = identity.substringBefore('|')

        /** Raised without an account, so only its computer tells it from another computer's. */
        val hasUnknownAccount: Boolean
            get() = identity == "$providerId|unknown" || (computer != null && identity == unknownIdentity(providerId, computer))

        val key: String
            get() =
                "$PREFIX.${encode(identity)}.${encode(window)}.$epoch.$threshold.${encode(computer.orEmpty())}.${asOf ?: ""}"

        val tag: String
            get() = "$LIMIT_TAG$identity.$window"

        fun isSameCycle(other: Long): Boolean =
            epoch == 0L || other == 0L || abs(epoch - other) <= CYCLE_TOLERANCE
    }

    private fun unknownIdentity(providerId: String, computer: String?): String =
        "$providerId|unknown${computer?.let { "@$it" }.orEmpty()}"

    /** The account a limit alert is about. An assumed account may be someone else's, so it counts as unknown. */
    private fun limitIdentity(provider: ProviderUsage): String =
        when {
            provider.accountIsAssumed -> unknownIdentity(provider.id, provider.sourceClientId)
            // No name, but the computer tells it apart, so it is known.
            provider.accountIdentity != null && provider.identityKey.startsWith("${provider.id}|unknown") ->
                "${provider.id}|$NAMELESS${provider.identityKey.substringAfter('|')}"
            else -> provider.identityKey
        }

    /**
     * The alerts an account has now, or null when it or its provider is off. [isIt] finds the account in
     * [state]. While it is missing there, the settings saved under [identity] count.
     */
    private fun activeAlerts(
        identity: String,
        state: MeterkatState,
        now: Instant,
        isIt: (ProviderUsage) -> Boolean,
    ): ProviderPreferences? {
        val preferences = state.preferences
        val provider = preferences.providers[identity.substringBefore('|')] ?: ProviderPreferences()
        if (!provider.enabled) return null
        ProviderList.displayed(state.providers, preferences, now).firstOrNull(isIt)?.let {
            return ProviderList.alerts(it, preferences)
        }
        if (state.providers.any { it.status != "not_signed_in" && isIt(it) }) return null
        val account = preferences.accounts[identity.replace("|$NAMELESS", "|")]
        return (account?.alerts ?: provider).takeIf { account?.shown != false }
    }

    /** Keys from 2.11.0 and earlier have the first five parts. */
    fun parse(key: String): FiredLimit? {
        val parts = key.split('.')
        if ((parts.size != 5 && parts.size != 7) || parts[0] != PREFIX) return null
        return runCatching {
                val identity = decode(parts[1])
                FiredLimit(
                    identity,
                    decode(parts[2]),
                    parts[3].toLong(),
                    parts[4].toInt(),
                    if (parts.size == 5) computerInIdentity(identity)
                    else decode(parts[5]).ifEmpty { null },
                    parts.getOrNull(6)?.toLongOrNull(),
                )
            }
            .getOrNull()
    }

    /** A computer's id has no dot, unlike the domain of an account named `unknown@example.com`. */
    private fun computerInIdentity(identity: String): String? =
        identity.substringAfter("|unknown@", "").takeIf { it.isNotEmpty() && '.' !in it }

    /** The entries whose time isn't up. */
    fun live(fired: Set<String>, now: Instant): Set<FiredLimit> =
        fired.mapNotNull(::parse).filterTo(mutableSetOf()) { limit ->
            (limit.epoch == 0L || limit.epoch + CYCLE_TOLERANCE > now.epochSecond) &&
                (limit.asOf == null || limit.asOf + MAXIMUM_AGE > now.epochSecond)
        }

    /** The live entries after a refresh. */
    fun updated(limits: Set<FiredLimit>, state: MeterkatState, now: Instant): Set<FiredLimit> {
        val computers = state.clients.mapTo(mutableSetOf()) { it.id }
        if (computers.isEmpty()) return emptySet()
        return limits
            .flatMap { limit ->
                val computerRemoved = limit.computer != null && limit.computer !in computers
                if (
                    computerRemoved &&
                        (limit.hasUnknownAccount ||
                            state.providers.none { limitIdentity(it) == limit.identity })
                )
                    handedOver(limit, state, computers, now)
                else listOf(limit)
            }
            .mapNotNullTo(mutableSetOf()) { updated(it, state, now) }
    }

    /**
     * A removed computer's entry, passed to the computers that stayed silent because of it, so they
     * don't alert now.
     */
    private fun handedOver(
        limit: FiredLimit,
        state: MeterkatState,
        computers: Set<String>,
        now: Instant,
    ): List<FiredLimit> =
        state.providers
            .filter { it.sourceClientId in computers }
            .flatMap { overLimit(it, state, now) }
            .filter { covers(limit, it.fired) }
            .map { limit.copy(identity = it.fired.identity, computer = it.fired.computer) }

    private fun updated(
        fired: FiredLimit,
        state: MeterkatState,
        now: Instant,
    ): FiredLimit? {
        var limit = fired
        state.providers.forEach { provider ->
            val noPlan = provider.status == "no_plan"
            if (provider.id != limit.providerId || !(isCurrent(provider) || (noPlan && !isStale(provider))))
                return@forEach
            val fetched = asOf(provider, now)
            if (fetched <= (limit.asOf ?: Long.MIN_VALUE) || !speaks(provider, limit)) return@forEach
            if (noPlan) return null
            // Missing from one reading or past its reset time, a window says nothing about this cycle.
            val window = provider.windows.firstOrNull { it.id == limit.window } ?: return@forEach
            val reset = instant(window.resetsAt)
            if (reset != null && reset <= now) return@forEach
            // The lower of the two, so moving the slider up and back doesn't lose the warning.
            val threshold =
                minOf(limit.threshold.toDouble(), ProviderList.alerts(provider, state.preferences).limitThreshold)
            if (window.effectivePercent(now) <= threshold - REFILL_MARGIN) return null
            limit =
                limit.copy(
                    asOf = fetched,
                    computer = provider.sourceClientId,
                    epoch = if (limit.epoch == 0L) reset?.epochSecond ?: 0L else limit.epoch,
                )
        }
        return limit
    }

    /**
     * Whether a reading is about the same usage as the limit: the same known account, or the same
     * computer when the limit was raised without an account.
     */
    private fun speaks(provider: ProviderUsage, limit: FiredLimit): Boolean =
        limitIdentity(provider) == limit.identity ||
            (limit.hasUnknownAccount && limit.computer != null && limit.computer == provider.sourceClientId)

    /**
     * A computer's clock may be wrong. Ahead, it mustn't make later readings look old. Far behind, it
     * mustn't make a new entry look a month old. Anything less may be the reading's real age: after a
     * long sleep the companion first answers with its last reading, days old and not marked stale.
     */
    private fun asOf(provider: ProviderUsage, now: Instant): Long {
        val fetched = instant(provider.fetchedAt)?.epochSecond ?: return now.epochSecond
        return if (fetched > now.epochSecond - (MAXIMUM_AGE - 86_400)) minOf(fetched, now.epochSecond) else now.epochSecond
    }

    private fun isStale(provider: ProviderUsage): Boolean = provider.stale || provider.sourceIsStale

    fun isCurrent(provider: ProviderUsage): Boolean = provider.status == "ok" && !isStale(provider)

    /**
     * Whether the warning with this [tag] stays on screen. [cycle] is 0 when unknown. The whole tag is
     * compared: a prefix can't tell `me@example.co` from `me@example.co.uk`.
     */
    fun keeps(
        tag: String,
        cycle: Long,
        postedAt: Long,
        limits: Set<FiredLimit>,
        state: MeterkatState,
        now: Instant,
    ): Boolean {
        val limit = limits.firstOrNull { it.tag == tag } ?: return false
        val settings = activeAlerts(limit.identity, state, now) { limitIdentity(it) == limit.identity } ?: return false
        return settings.limitAlerts &&
            postedAt + MAXIMUM_AGE > now.epochSecond &&
            (cycle == 0L || cycle + CYCLE_TOLERANCE > now.epochSecond)
    }

    data class DueLimit(
        val provider: ProviderUsage,
        val window: UsageWindow,
        val percent: Double,
        val fired: FiredLimit,
    )

    fun dueLimits(state: MeterkatState, limits: Set<FiredLimit>, now: Instant): List<DueLimit> {
        val over =
            ProviderList.displayed(state.providers, state.preferences, now)
                .filter { isCurrent(it) && ProviderList.alerts(it, state.preferences).limitAlerts }
                .flatMap { overLimit(it, state, now) }
        val covering = limits.toMutableSet()
        // Known accounts first: an unknown one may be any of them, so it mustn't silence two.
        return over.sortedBy { it.fired.hasUnknownAccount }.filter { due ->
            covering.none { covers(it, due.fired) }.also { if (it) covering += due.fired }
        }
    }

    /** The provider's windows at or over its threshold, whether or not an alert covers them. */
    private fun overLimit(provider: ProviderUsage, state: MeterkatState, now: Instant): List<DueLimit> {
        val threshold = ProviderList.alerts(provider, state.preferences).limitThreshold
        return provider.windows.mapNotNull { window ->
            val percent = window.effectivePercent(now)
            if (percent < threshold) return@mapNotNull null
            val fired =
                FiredLimit(
                    limitIdentity(provider),
                    window.id,
                    instant(window.resetsAt)?.epochSecond ?: 0L,
                    threshold.toInt(),
                    provider.sourceClientId,
                    asOf(provider, now),
                )
            DueLimit(provider, window, percent, fired)
        }
    }

    /**
     * Whether a delivered alert already told the user about [due]. A higher threshold covers a lower
     * one, so lowering the slider doesn't alert again.
     */
    private fun covers(limit: FiredLimit, due: FiredLimit): Boolean {
        if (
            limit.providerId != due.providerId ||
                limit.window != due.window ||
                limit.threshold < due.threshold ||
                !limit.isSameCycle(due.epoch)
        )
            return false
        val sameComputer = limit.computer != null && limit.computer == due.computer
        // One computer that lost or found its account between two readings.
        if (sameComputer && (limit.hasUnknownAccount || due.hasUnknownAccount)) return true
        if (limit.identity == due.identity) return true
        // When one of two computers reports no account, a matching reset time most likely means the
        // same login. Two computers without accounts count as two, as in 2.11.0.
        return limit.hasUnknownAccount != due.hasUnknownAccount && limit.epoch != 0L && due.epoch != 0L
    }

    /**
     * How long until a warning expires on its own. A reset date too far away is a bad reading, and
     * its milliseconds may not fit in a Long.
     */
    fun timeoutMillis(now: Instant, epoch: Long): Long {
        val seconds = if (epoch == 0L) MAXIMUM_AGE else epoch + CYCLE_TOLERANCE - now.epochSecond
        return seconds.coerceIn(1, MAXIMUM_AGE) * 1000
    }

    /** An alarm time that can't overflow into the past. */
    fun alarmMillis(epochSecond: Long): Long = epochSecond.coerceIn(0L, Long.MAX_VALUE / 1000) * 1000

    data class ResetReminder(val tag: String, val identity: String, val postTime: Long)

    /** Tags of every reminder but the newest one of each account. */
    fun supersededReminders(reminders: List<ResetReminder>): List<String> =
        reminders.groupBy { it.identity }.values.flatMap { sameAccount ->
            sameAccount.sortedByDescending { it.postTime }.drop(1).map { it.tag }
        }

    /**
     * The account of a reset reminder, from either tag format. A tag from 2.11.0 joins the account
     * and window with a dot, so it is matched whole against the pairs in the delivery history
     * ([preferenceKeys]) and the windows in [state].
     */
    fun resetIdentity(tag: String, preferenceKeys: Set<String>, state: MeterkatState): String? {
        if (tag.startsWith(ACCOUNT_RESET_TAG))
            return runCatching { decode(tag.removePrefix(ACCOUNT_RESET_TAG)) }.getOrNull()
        if (!tag.startsWith(OLD_RESET_TAG)) return null
        val delivered =
            preferenceKeys.filter { it.startsWith(RESET_FIRED) }.mapNotNull { key ->
                val parts = key.removePrefix(RESET_FIRED).split('.')
                if (parts.size != 2) null
                else runCatching { decode(parts[0]) to decode(parts[1]) }.getOrNull()
            }
        val reported = state.providers.flatMap { p -> p.windows.map { p.identityKey to it.id } }
        return (delivered + reported)
            .firstOrNull { (identity, window) -> "$OLD_RESET_TAG$identity.$window" == tag }
            ?.first
    }

    fun resetNotificationTag(identity: String): String = "$ACCOUNT_RESET_TAG${encode(identity)}"

    fun resetWasFired(previousCycle: Long, cycle: Long): Boolean =
        previousCycle != 0L && abs(previousCycle - cycle) <= CYCLE_TOLERANCE

    fun resetDeliveryPreferenceKey(identity: String, window: String): String =
        "$RESET_FIRED${encode(identity)}.${encode(window)}"

    /**
     * Whether an alarm that this refresh didn't renew should stay. A missing account may only be
     * behind a failed reading, and delivery checks again that it is back. An alarm can go off late,
     * so one for a missing account is dropped a day after its [cycle].
     */
    fun keepsResetAlarm(identity: String, window: String, cycle: Long, state: MeterkatState, now: Instant): Boolean {
        val settings = activeAlerts(identity, state, now) { it.identityKey == identity } ?: return false
        return window in settings.resetWindows &&
            (state.providers.any { it.identityKey == identity } || cycle + 86_400 > now.epochSecond)
    }

    /** Whether a kept alarm must be set again, because no current reading does: a reboot drops it. */
    fun restoresResetAlarm(identity: String, cycle: Long, state: MeterkatState, now: Instant): Boolean =
        cycle > now.epochSecond && state.providers.none { it.identityKey == identity && isCurrent(it) }

    private fun encode(value: String): String =
        Base64.getUrlEncoder().withoutPadding().encodeToString(value.toByteArray(Charsets.UTF_8))

    private fun decode(value: String): String =
        String(Base64.getUrlDecoder().decode(value), Charsets.UTF_8)
}
