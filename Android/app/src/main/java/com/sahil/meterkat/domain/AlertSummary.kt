package com.sahil.meterkat.domain

import com.sahil.meterkat.model.ProviderPreferences
import com.sahil.meterkat.model.ProviderUsage
import com.sahil.meterkat.model.UsagePreferences
import com.sahil.meterkat.model.keyUsesApiKey
import com.sahil.meterkat.model.providerNames
import com.sahil.meterkat.model.providerSlots
import java.util.Locale

/** The subtitles of the Providers and Alerts settings pages. Pure, so it is unit tested. */
object AlertSummary {
    fun preferences(prefs: UsagePreferences, id: String): ProviderPreferences =
        prefs.providers[id] ?: ProviderPreferences()

    /** "Claude, ChatGPT and 3 more". */
    fun providers(prefs: UsagePreferences, reported: List<ProviderUsage>): String {
        val names = ProviderList.added(prefs, reported).map { providerNames[it] ?: it }
        return when (names.size) {
            0 -> "None added"
            1, 2 -> names.joinToString(" and ")
            else -> "${names[0]}, ${names[1]} and ${names.size - 2} more"
        }
    }

    /** "4 accounts · 1 hidden", or null for a provider with one account. */
    fun accounts(id: String, prefs: UsagePreferences, reported: List<ProviderUsage>): String? {
        val accounts = ProviderList.accounts(id, reported, prefs).ifEmpty { return null }
        if (accounts.size == 1) return null
        val hidden = accounts.count { !ProviderList.isShown(it, prefs) }
        return "${accounts.size} accounts" + if (hidden > 0) " · $hidden hidden" else ""
    }

    /** "Max plan", or what is wrong. The same words as `ProviderID.statusSummary` on the iPhone. */
    fun status(usage: ProviderUsage): String =
        when (usage.status) {
            "ok" -> usage.planLabel?.let { if (usage.id == "openrouter") "$it tier" else "$it plan" } ?: "Signed in"
            "not_signed_in" -> if (usage.id in keyUsesApiKey) "No API key on your computer" else "Not signed in on your computer"
            "no_plan" -> if (usage.id == "opencode") "No Go plan" else "No plan with limits"
            else -> "Couldn't fetch usage"
        }

    /** The line under an account in its provider's list: "Max plan · own alerts" or "Hidden". */
    fun account(usage: ProviderUsage, prefs: UsagePreferences): String =
        when {
            !ProviderList.isShown(usage, prefs) -> "Hidden"
            ProviderList.hasOwnAlerts(usage, prefs) -> "${status(usage)} · own alerts"
            else -> status(usage)
        }

    /** The limits a provider can remind about: its known slots, then any others it reports. */
    fun windows(id: String, reported: List<ProviderUsage>): List<String> =
        (providerSlots[id].orEmpty() + reported.filter { it.id == id }.flatMap { it.windows }.map { it.id }).distinct()

    /** How many of [id]'s limits have a reset reminder on. */
    fun reminders(id: String, prefs: UsagePreferences, reported: List<ProviderUsage>): Int {
        val on = preferences(prefs, id).resetWindows
        return windows(id, reported).count { it in on }
    }

    /** The Alerts row on the Settings root: "Limit warnings on for 3 providers" or "No alerts on". */
    fun alerts(prefs: UsagePreferences, reported: List<ProviderUsage>): String {
        val on = ProviderList.added(prefs, reported)
        val warnings = on.count { preferences(prefs, it).limitAlerts }
        val reminders = on.count { reminders(it, prefs, reported) > 0 }
        return when {
            warnings > 0 -> "Limit warnings on for ${count(warnings, "provider")}"
            reminders > 0 -> "Reset reminders on for ${count(reminders, "provider")}"
            else -> "No alerts on"
        }
    }

    /** One provider's alerts: "Warn at 80% used · 2 reset reminders", or "No alerts". */
    fun provider(id: String, prefs: UsagePreferences, reported: List<ProviderUsage>): String {
        val p = preferences(prefs, id)
        val reminders = reminders(id, prefs, reported)
        return listOfNotNull(
                if (p.limitAlerts) "Warn at ${threshold(p.limitThreshold, prefs.remaining)}" else null,
                if (reminders > 0) count(reminders, "reset reminder") else null,
            )
            .joinToString(" · ")
            .ifEmpty { "No alerts" }
    }

    /** "80% used", or "20% left" when the app shows what remains. */
    fun threshold(value: Double, remaining: Boolean): String {
        val shown = if (remaining) 100 - value else value
        return String.format(Locale.US, "%.0f%%", shown) + if (remaining) " left" else " used"
    }

    private fun count(n: Int, noun: String) = if (n == 1) "1 $noun" else "$n ${noun}s"
}
