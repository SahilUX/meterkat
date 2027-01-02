package com.sahil.meterkat.background

import com.sahil.meterkat.domain.ClientMerge
import com.sahil.meterkat.model.AccountPreferences
import com.sahil.meterkat.model.ClientRecord
import com.sahil.meterkat.model.MeterkatState
import com.sahil.meterkat.model.ProviderPreferences
import com.sahil.meterkat.model.ProviderUsage
import com.sahil.meterkat.model.UsagePreferences
import com.sahil.meterkat.model.UsageSnapshot
import com.sahil.meterkat.model.UsageWindow
import java.time.Instant
import java.util.Base64

/**
 * Paired computers and the notifications their readings lead to, with the rules run in the order
 * `Alerts.process` runs them. Times are seconds after [START]. The iPhone's `AlertSimulation` does the
 * same, so both platforms can run the same scenarios.
 */
internal class AlertSimulation(vararg computers: String) {
    data class Warning(val tag: String, val cycle: Long, val postedAt: Long)

    var clients = computers.map { ClientRecord(it, "Computer", emptyList()) }
    var offline = emptySet<String>()
    var settings = ProviderPreferences()
    var accounts = emptyMap<String, AccountPreferences>()
    var screen = emptyList<Warning>()
    var fired = emptySet<String>()

    fun copy() =
        AlertSimulation().also {
            it.clients = clients
            it.offline = offline
            it.settings = settings
            it.accounts = accounts
            it.screen = screen
            it.fired = fired
        }

    /** [percent] null leaves the window out. [fetched] is when the companion read it. */
    fun report(
        computer: String,
        percent: Double?,
        account: String? = null,
        id: String = "claude",
        reset: Long? = WEEK_END,
        fetched: Long,
        status: String = "ok",
        stale: Boolean = false,
    ) {
        val windows =
            listOfNotNull(
                percent?.let {
                    UsageWindow("weekly", "weekly", "Weekly", it, reset?.let { s -> START.plusSeconds(s).toString() })
                }
            )
        val usage =
            ProviderUsage(
                id,
                id,
                account = account,
                status = status,
                fetchedAt = START.plusSeconds(fetched).toString(),
                windows = windows,
                stale = stale,
            )
        snapshot(computer, UsageSnapshot(START.toString(), providers = listOf(usage)))
    }

    fun snapshot(computer: String, snapshot: UsageSnapshot?) {
        clients = clients.map { if (it.id == computer) it.copy(snapshot = snapshot) else it }
    }

    val state: MeterkatState
        get() =
            ClientMerge.merge(
                clients.map { it.copy(error = if (it.id in offline) "Offline" else null) },
                UsagePreferences(providers = listOf("claude", "openai", "openrouter").associateWith { settings }, accounts = accounts),
            )

    /** Returns the alerts that sound. */
    fun refresh(time: Long): List<AlertRules.DueLimit> {
        val now = START.plusSeconds(time)
        val state = state
        val limits = AlertRules.updated(AlertRules.live(fired, now), state, now)
        screen = screen.filter { AlertRules.keeps(it.tag, it.cycle, it.postedAt, limits, state, now) }
        val due = AlertRules.dueLimits(state, limits, now)
        due.forEach { alert ->
            screen =
                screen.filter { it.tag != alert.fired.tag } +
                    Warning(alert.fired.tag, alert.fired.epoch, now.epochSecond)
        }
        fired = (limits + due.map { it.fired }).mapTo(mutableSetOf()) { it.key }
        return due
    }

    companion object {
        const val A = "00000000-0000-0000-0000-00000000000a"
        const val B = "00000000-0000-0000-0000-00000000000b"
        const val C = "00000000-0000-0000-0000-00000000000c"
        const val WEEK_END = 3 * 86_400L
        val START: Instant = Instant.parse("2026-10-24T21:50:51Z")

        /** A fired key as 2.11.0 wrote it. */
        fun oldKey(identity: String, window: String, epoch: Long, threshold: Int): String {
            fun encode(value: String) =
                Base64.getUrlEncoder().withoutPadding().encodeToString(value.toByteArray())
            return "v1.${encode(identity)}.${encode(window)}.$epoch.$threshold"
        }
    }
}
