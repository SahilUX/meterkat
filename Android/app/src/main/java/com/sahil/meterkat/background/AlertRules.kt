package com.sahil.meterkat.background

import com.sahil.meterkat.model.MeterkatState
import com.sahil.meterkat.model.ProviderPreferences
import com.sahil.meterkat.model.ProviderUsage
import com.sahil.meterkat.model.instant
import java.time.Instant
import java.util.Base64
import kotlin.math.abs

/** Pure key and reconciliation rules shared by alert delivery and JVM tests. */
internal object AlertRules {
    private const val PREFIX = "v1"
    const val LIMIT_TAG = "meterkat.limit."
    /** Reset reminders posted by 2.11.0 and earlier, one per window. */
    const val OLD_RESET_TAG = "meterkat.reset.notification."
    const val ACCOUNT_RESET_TAG = "meterkat.reset.account."
    private const val RESET_FIRED = "reset_fired."
    /** Reset times jitter between fetches. Within this many seconds they are the same cycle. */
    private const val CYCLE_TOLERANCE = 300L
    /**
     * Usage must fall this many points below the threshold to count as a refill. A smaller dip
     * keeps the warning, so usage hovering around the threshold doesn't alert again.
     */
    const val REFILL_MARGIN = 5.0
    private const val MAX_TIMEOUT_SECONDS = 366L * 86_400

    /** A limit warning that is on screen, as read back from its notification. */
    data class LimitWarning(
        val identity: String,
        val window: String,
        /** When the window it warns about resets, or 0 when unknown. */
        val cycle: Long,
        /** The computer that reported the usage. Null on warnings posted by 2.11.0 and earlier. */
        val computer: String?,
    ) {
        val providerId: String
            get() = identity.substringBefore('|')
    }

    enum class Verdict {
        Keep,
        Clear,
        /** Clears it and lets the same cycle alert again if the account comes back over the limit. */
        ClearAndForget,
    }

    fun thresholdKey(identity: String, window: String, epoch: Long, threshold: Int): String =
        "$PREFIX.${encode(identity)}.${encode(window)}.$epoch.$threshold"

    fun covers(
        existingKey: String,
        identity: String,
        window: String,
        epoch: Long,
        threshold: Int,
    ): Boolean {
        val parsed = parse(existingKey) ?: return false
        return parsed.identity == identity &&
            parsed.window == window &&
            parsed.threshold >= threshold &&
            abs(parsed.epoch - epoch) <= CYCLE_TOLERANCE
    }

    fun shouldFireThreshold(percent: Double, threshold: Double, alreadyCovered: Boolean): Boolean =
        percent >= threshold && !alreadyCovered

    fun limitTag(identity: String, window: String): String = "$LIMIT_TAG$identity.$window"

    /**
     * The warning behind a [tag] posted by 2.11.0 or earlier, which stored nothing else in the
     * notification. Its fired key has the exact account and window; the tag alone can't tell
     * `me@example.co` from `me@example.co.uk`. Null when there is no key: that version dropped it
     * once the cycle ended.
     */
    fun oldWarning(tag: String, fired: Set<String>): LimitWarning? =
        fired.mapNotNull(::parse)
            .filter { limitTag(it.identity, it.window) == tag }
            .maxByOrNull { it.epoch }
            ?.let { LimitWarning(it.identity, it.window, it.epoch, computer = null) }

    fun verdict(warning: LimitWarning, state: MeterkatState, now: Instant): Verdict {
        val settings = state.preferences.providers[warning.providerId] ?: ProviderPreferences()
        if (!settings.enabled || !settings.limitAlerts) return Verdict.Clear
        if (warning.cycle != 0L && warning.cycle <= now.epochSecond) return Verdict.Clear
        val provider =
            state.providers.firstOrNull { it.identityKey == warning.identity }
                ?: return verdictForMissingAccount(warning, state)
        if (!isCurrent(provider)) return Verdict.Keep
        val window =
            provider.windows.firstOrNull { it.id == warning.window }
                ?: return if (warning.cycle == 0L) Verdict.ClearAndForget else Verdict.Keep
        val reset = instant(window.resetsAt)
        if (reset != null) {
            if (reset <= now) return Verdict.Clear
            if (warning.cycle != 0L && abs(warning.cycle - reset.epochSecond) > CYCLE_TOLERANCE)
                return Verdict.Clear
        }
        return if (window.effectivePercent(now) <= settings.limitThreshold - REFILL_MARGIN) Verdict.Clear
        else Verdict.Keep
    }

    /**
     * A missing account doesn't mean its limit reset: a provider that fails right after its
     * companion restarts is reported without an account.
     */
    private fun verdictForMissingAccount(warning: LimitWarning, state: MeterkatState): Verdict {
        val computers = state.clients.map { it.id }
        if (computers.isEmpty()) return Verdict.ClearAndForget
        if (warning.computer != null && warning.computer !in computers) return Verdict.ClearAndForget
        val mayBeTheAccount =
            state.providers.any {
                it.id == warning.providerId && (!isCurrent(it) || it.account.isNullOrBlank())
            }
        if (mayBeTheAccount) return Verdict.Keep
        // A warning without an account is superseded once the account is known, and one without a
        // reset time would otherwise stay forever.
        val account = warning.identity.substringAfter('|')
        val isUnknown = account == "unknown" || account.startsWith("unknown@")
        return if (warning.cycle == 0L || isUnknown) Verdict.ClearAndForget else Verdict.Keep
    }

    fun isCurrent(provider: ProviderUsage): Boolean =
        provider.status == "ok" && !provider.stale && !provider.sourceIsStale

    /**
     * The fired keys that still apply: without cycles that ended, warnings cleared with
     * [Verdict.ClearAndForget], and windows that refilled.
     */
    fun remainingFired(
        fired: Set<String>,
        forgotten: List<LimitWarning>,
        state: MeterkatState,
        now: Instant,
    ): Set<String> =
        fired.filterTo(mutableSetOf()) { key ->
            val limit = parse(key) ?: return@filterTo false
            if (limit.epoch != 0L && limit.epoch <= now.epochSecond) return@filterTo false
            if (forgotten.any { it.identity == limit.identity && it.window == limit.window })
                return@filterTo false
            val provider =
                state.providers.firstOrNull { it.identityKey == limit.identity && isCurrent(it) }
                    ?: return@filterTo true
            val window =
                provider.windows.firstOrNull { it.id == limit.window } ?: return@filterTo true
            if (instant(window.resetsAt)?.let { it <= now } == true) return@filterTo true
            val settings = state.preferences.providers[provider.id] ?: ProviderPreferences()
            // The lower of the two thresholds: a key for 95% still silences an 80% alert after the
            // slider moved down, so usage falling to 88% must not drop it.
            val threshold = minOf(limit.threshold.toDouble(), settings.limitThreshold)
            window.effectivePercent(now) > threshold - REFILL_MARGIN
        }

    /**
     * How long until a warning should expire on its own, or null to skip the timeout: a reset date
     * that far away is a bad reading, and its milliseconds may not fit in a Long.
     */
    fun timeoutMillis(now: Instant, reset: Instant): Long? {
        val seconds = reset.epochSecond - now.epochSecond
        if (reset <= now || seconds > MAX_TIMEOUT_SECONDS) return null
        return (reset.toEpochMilli() - now.toEpochMilli()).coerceAtLeast(1)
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

    /** Failed providers retain an existing reminder unless current settings disable it. */
    fun keepResetAlarm(
        providerPresent: Boolean,
        providerEnabled: Boolean,
        windowEnabled: Boolean,
    ): Boolean = providerPresent && providerEnabled && windowEnabled

    private data class ThresholdKey(
        val identity: String,
        val window: String,
        val epoch: Long,
        val threshold: Int,
    )

    private fun parse(key: String): ThresholdKey? {
        val parts = key.split('.')
        if (parts.size != 5 || parts[0] != PREFIX) return null
        return runCatching {
            ThresholdKey(decode(parts[1]), decode(parts[2]), parts[3].toLong(), parts[4].toInt())
        }
            .getOrNull()
    }

    private fun encode(value: String): String =
        Base64.getUrlEncoder().withoutPadding().encodeToString(value.toByteArray(Charsets.UTF_8))

    private fun decode(value: String): String =
        String(Base64.getUrlDecoder().decode(value), Charsets.UTF_8)
}
