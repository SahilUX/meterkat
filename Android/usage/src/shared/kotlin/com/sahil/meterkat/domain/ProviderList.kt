package com.sahil.meterkat.domain

import com.sahil.meterkat.model.AccountPreferences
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

    // Accounts: the same rules as `UsageSettings` in Shared.

    /** A provider's signed-in accounts in display order, hidden ones in their place. */
    fun accounts(id: String, reported: List<ProviderUsage>, prefs: UsagePreferences): List<ProviderUsage> =
        reported.filter { it.id == id && it.status != "not_signed_in" }
            .sortedBy { p -> prefs.accountOrder.indexOf(p.identityKey).let { if (it < 0) Int.MAX_VALUE else it } }

    /**
     * What the app, widgets, watch and alerts show: the providers in the list, without hidden accounts,
     * in the order of Settings, and named when a provider has several.
     */
    fun displayed(reported: List<ProviderUsage>, prefs: UsagePreferences, now: Instant = Instant.now()): List<ProviderUsage> {
        val shown = reported.map { it.id }.distinct().filter { prefs.providers[it]?.enabled != false }.flatMap { id ->
            val accounts = accounts(id, reported, prefs)
            val visible = accounts.filter { isShown(it, prefs) }
            when {
                accounts.isEmpty() -> listOf(reported.first { it.id == id })
                // The switch can't be changed on a provider's only account, so it mustn't blank the provider.
                accounts.size == 1 -> accounts
                visible.size < 2 -> visible
                else -> {
                    val names = visible.map { it.account }
                    visible.mapIndexed { index, usage -> usage.copy(accountPeers = names, accountPosition = index) }
                }
            }
        }
        return sorted(shown, prefs, now)
    }

    /** The signed-in accounts [displayed] leaves out of a provider that is in the list. */
    fun hidden(reported: List<ProviderUsage>, prefs: UsagePreferences): List<ProviderUsage> {
        val shown = displayed(reported, prefs).map { it.identityKey }.toSet()
        return reported.filter {
            it.identityKey !in shown && it.status != "not_signed_in" && prefs.providers[it.id]?.enabled != false
        }
    }

    fun isShown(usage: ProviderUsage, prefs: UsagePreferences): Boolean = prefs.accounts[usage.identityKey]?.shown ?: true

    /** The alerts of an account: its own, else its provider's. */
    fun alerts(usage: ProviderUsage, prefs: UsagePreferences): ProviderPreferences =
        prefs.accounts[usage.identityKey]?.alerts ?: prefs.providers[usage.id] ?: ProviderPreferences()

    fun hasOwnAlerts(usage: ProviderUsage, prefs: UsagePreferences): Boolean = prefs.accounts[usage.identityKey]?.alerts != null

    fun setShown(shown: Boolean, usage: ProviderUsage, prefs: UsagePreferences): UsagePreferences =
        setAccount(usage, prefs) { it.copy(shown = shown) }

    /** Gives an account alerts of its own, or with null its provider's again. */
    fun setAlerts(alerts: ProviderPreferences?, usage: ProviderUsage, prefs: UsagePreferences): UsagePreferences =
        setAccount(usage, prefs) { it.copy(alerts = alerts) }

    private fun setAccount(usage: ProviderUsage, prefs: UsagePreferences, change: (AccountPreferences) -> AccountPreferences): UsagePreferences {
        val changed = change(prefs.accounts[usage.identityKey] ?: AccountPreferences())
        return prefs.copy(
            accounts =
                if (changed == AccountPreferences()) prefs.accounts - usage.identityKey
                else prefs.accounts + (usage.identityKey to changed),
        )
    }

    /** Saves the order the user dragged a provider's accounts into, by `identityKey`. */
    fun reorderAccounts(keys: List<String>, prefs: UsagePreferences): UsagePreferences =
        prefs.copy(accountOrder = prefs.accountOrder.filter { it !in keys } + keys)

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
