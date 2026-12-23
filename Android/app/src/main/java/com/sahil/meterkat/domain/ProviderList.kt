package com.sahil.meterkat.domain

import com.sahil.meterkat.model.ProviderPreferences
import com.sahil.meterkat.model.ProviderSort
import com.sahil.meterkat.model.ProviderUsage
import com.sahil.meterkat.model.UsagePreferences
import com.sahil.meterkat.model.instant
import com.sahil.meterkat.model.keyUsesApiKey
import com.sahil.meterkat.model.providerNames
import java.time.Instant

/** Which providers the Settings list holds, and the one order the app shows providers in. */
object ProviderList {
    /**
     * Whether [id] is in the list. Without a saved choice it is when a companion reports it, which
     * is also when the Usage page shows it.
     */
    fun isAdded(id: String, prefs: UsagePreferences, reported: List<ProviderUsage>): Boolean =
        prefs.providers[id]?.enabled ?: reported.any { it.id == id }

    /** The providers in the list, in display order. */
    fun added(prefs: UsagePreferences, reported: List<ProviderUsage>, now: Instant = Instant.now()): List<String> =
        ordered(providerNames.keys.filter { isAdded(it, prefs, reported) }, prefs, reported, now)

    /** The rest, the ones already signed in on a computer first. */
    fun toAdd(prefs: UsagePreferences, reported: List<ProviderUsage>): List<String> =
        providerNames.keys
            .filter { !isAdded(it, prefs, reported) }
            .sortedByDescending { id -> reported.any { it.id == id && it.status != "not_signed_in" } }

    /** Adds [id] or takes it out. Its alert choices are kept either way. */
    fun set(id: String, added: Boolean, prefs: UsagePreferences): UsagePreferences {
        val choice = (prefs.providers[id] ?: ProviderPreferences()).copy(enabled = added)
        val order = prefs.providerOrder
        return prefs.copy(
            providers = prefs.providers + (id to choice),
            providerOrder = if (order.isEmpty()) order else (order - id) + if (added) listOf(id) else emptyList(),
        )
    }

    /** Saves the order the user dragged the list into. */
    fun reorder(ids: List<String>, prefs: UsagePreferences): UsagePreferences =
        prefs.copy(providerOrder = ids, providerSort = ProviderSort())

    fun moved(ids: List<String>, from: Int, to: Int): List<String> =
        if (from !in ids.indices || to !in ids.indices) ids
        else ids.toMutableList().apply { add(to, removeAt(from)) }

    /** Every reported account in display order. Providers this build doesn't know come last. */
    fun sorted(providers: List<ProviderUsage>, prefs: UsagePreferences, now: Instant = Instant.now()): List<ProviderUsage> {
        val order = ordered(providerNames.keys.toList(), prefs, providers, now)
        return providers.sortedBy { p -> order.indexOf(p.id).let { if (it < 0) Int.MAX_VALUE else it } }
    }

    /** What the Add list says about a provider: what's still needed on the computer, or its plan. */
    fun hint(id: String, reported: List<ProviderUsage>): String {
        val usage = reported.firstOrNull { it.id == id && it.status != "not_signed_in" }
        return when {
            reported.isNotEmpty() && reported.none { it.id == id } -> "Not reported by your computer. Check it's turned on there."
            usage == null && id in keyUsesApiKey -> "Needs an API key on your computer"
            usage == null -> "Needs a sign-in on your computer"
            usage.status == "ok" -> usage.planLabel?.let { "$it plan" } ?: "Signed in"
            usage.status == "no_plan" -> "No plan with limits"
            else -> "Couldn't fetch usage"
        }
    }

    /** Providers without the sorted value come last in either direction. */
    private fun ordered(
        ids: List<String>,
        prefs: UsagePreferences,
        reported: List<ProviderUsage>,
        now: Instant,
    ): List<String> {
        val mine = ids.sortedBy { id -> prefs.providerOrder.indexOf(id).let { if (it < 0) Int.MAX_VALUE else it } }
        fun windows(id: String) = reported.filter { it.id == id }.flatMap { it.windows }
        val sort = prefs.providerSort
        val value: (String) -> Double? =
            when (sort.key) {
                ProviderSort.NAME -> {
                    val names = mine.sortedBy { providerNames[it].orEmpty().lowercase() }
                    return if (sort.descending) names.reversed() else names
                }
                ProviderSort.USAGE_LEFT -> { id ->
                    windows(id).minOfOrNull { 100 - it.effectivePercent(now) }
                }
                ProviderSort.NEXT_RESET -> { id ->
                    windows(id).mapNotNull { instant(it.resetsAt) }.filter { it.isAfter(now) }.minOrNull()
                        ?.toEpochMilli()?.toDouble()
                }
                else -> return mine
            }
        val (known, unknown) = mine.map { it to value(it) }.partition { it.second != null }
        val sorted = if (sort.descending) known.sortedByDescending { it.second } else known.sortedBy { it.second }
        return (sorted + unknown).map { it.first }
    }
}
