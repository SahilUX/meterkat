package com.sahil.meterkat.domain

import com.sahil.meterkat.model.ClientRecord
import com.sahil.meterkat.model.CompanionRoute
import com.sahil.meterkat.model.PairingConfig
import com.sahil.meterkat.model.instant
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/** "Linux, headless", "macOS". Null when the companion is too old to say. */
fun systemLabel(platform: String?, headless: Boolean?): String? {
    val os =
        when (platform) {
            null -> return null
            "macos" -> "macOS"
            "linux" -> "Linux"
            else -> platform.replaceFirstChar { it.titlecase(Locale.ROOT) }
        }
    return if (headless == true) "$os, headless" else os
}

enum class Reachability(val label: String) {
    Reachable("Reachable"),
    Unreachable("Unreachable"),
    Rejected("Token rejected"),
    Checking("Not checked yet"),
}

fun reachability(client: ClientRecord): Reachability =
    when {
        client.authRejected -> Reachability.Rejected
        client.error != null -> Reachability.Unreachable
        client.snapshot != null -> Reachability.Reachable
        else -> Reachability.Checking
    }

const val UNREACHABLE_ERROR = "Couldn't reach this client. Check that Meterkat is running on it, the pairing link, or Tailscale."

/** [ClientRecord.authRejected] outlasts a later network failure; this is about the latest answer. */
fun isRejectedNow(client: ClientRecord): Boolean = client.authRejected && client.error != UNREACHABLE_ERROR

fun roleLabel(role: String?): String? =
    when (role) {
        "owner" -> "Owner access"
        "viewer" -> "Viewer"
        else -> null
    }

/** "just now", "5 minutes ago", "3 days ago". Null for a time that is missing or unreadable. */
fun relativeTime(iso: String?, now: Instant): String? {
    val then = instant(iso) ?: return null
    val seconds = (now.epochSecond - then.epochSecond).coerceAtLeast(0)
    fun plural(value: Long, unit: String) = "$value $unit${if (value == 1L) "" else "s"} ago"
    return when {
        seconds < 60 -> "just now"
        seconds < 3600 -> plural(seconds / 60, "minute")
        seconds < 86_400 -> plural(seconds / 3600, "hour")
        seconds < 30 * 86_400L -> plural(seconds / 86_400, "day")
        else -> plural(seconds / (30 * 86_400L), "month")
    }
}

/** A device's last activity: "5 minutes ago", or "never" when it has not been used. */
fun lastActive(iso: String?, now: Instant): String = relativeTime(iso, now) ?: "never"

/** Exact local time shown on tap, e.g. "25 Oct 2026, 06:30". */
fun exactTime(iso: String?, zone: ZoneId = ZoneId.systemDefault()): String =
    instant(iso)?.let { DateTimeFormatter.ofPattern("d MMM yyyy, HH:mm", Locale.getDefault()).withZone(zone).format(it) }
        ?: "never"

/** True when the two lists share an address (trailing slashes and case in the host ignored). */
fun routesOverlap(a: List<CompanionRoute>, b: List<CompanionRoute>): Boolean {
    fun key(route: CompanionRoute) = route.baseURL.trimEnd('/').lowercase(Locale.ROOT)
    val known = a.map(::key).toSet()
    return b.any { key(it) in known }
}

/** What to do with a link once the companion has answered. */
sealed interface PairingPlan {
    data object Add : PairingPlan

    /** [id]'s entry gets the new token. [previous] is what it held for the same computer. */
    data class Update(val id: String, val previous: ClientRecord?) : PairingPlan

    data class Refuse(val message: String) : PairingPlan
}

/**
 * Whether [existing] is the companion behind a link. Its id decides when both are known. Otherwise a
 * shared address does, and a shared remote one if either has any: two networks can each have a
 * computer at the same local address, and a wrong match would send one computer's token to the other.
 */
fun isSameCompanion(existing: ClientRecord, routes: List<CompanionRoute>, companionId: String?): Boolean {
    val known = existing.snapshot?.companionId
    if (known != null && companionId != null) return known == companionId
    if (!routesOverlap(existing.routes, routes)) return false
    val before = existing.routes.filter { it.kind == "remote" }
    val after = routes.filter { it.kind == "remote" }
    return before.isEmpty() && after.isEmpty() || routesOverlap(before, after)
}

/** Whether [client]'s last answer came from the companion with this id. */
fun hasId(client: ClientRecord, companionId: String?): Boolean =
    companionId != null && client.snapshot?.companionId == companionId

/**
 * Pairing a listed computer updates its entry, and a viewer link never takes a working owner token
 * away. [role] is null when the companion gave its shared token. [replaceId] and [ownerFor] name the
 * entry the user chose to replace, or to get owner access on.
 */
fun planPairing(
    clients: List<ClientRecord>,
    routes: List<CompanionRoute>,
    companionId: String?,
    role: String?,
    replaceId: String? = null,
    ownerFor: String? = null,
): PairingPlan {
    // An exact id beats an address, and the entry being replaced wins when a computer is listed twice.
    val known =
        if (role == null) null
        else
            clients.filter { isSameCompanion(it, routes, companionId) }
                .sortedByDescending { it.id == replaceId }
                .maxByOrNull { hasId(it, companionId) }
    val chosen = clients.firstOrNull { it.id == ownerFor }
    return when {
        // Two computers can share a name, so the companion's id or an address has to match.
        ownerFor != null && role == "owner" && (chosen == null || !isSameCompanion(chosen, routes, companionId)) ->
            PairingPlan.Refuse("Couldn't confirm that the link is for ${chosen?.name ?: "this client"}.")
        ownerFor != null ->
            if (role == "owner") PairingPlan.Update(ownerFor, chosen)
            else
                PairingPlan.Refuse(
                    "That is a viewer link. Run meterkat pair --owner on the client to make an owner link."
                )
        known != null && replaceId != null && known.id != replaceId ->
            PairingPlan.Refuse("This client is already paired, as ${known.name}.")
        known != null && known.isOwner && !known.authRejected && role != "owner" ->
            PairingPlan.Refuse("This phone already has owner access to ${known.name}.")
        replaceId != null -> PairingPlan.Update(replaceId, known)
        known != null -> PairingPlan.Update(known.id, known)
        else -> PairingPlan.Add
    }
}

/**
 * How to remove a device a link left behind. Real ids are hex. Anything else came from a server that
 * isn't a companion, and mustn't end up in a command.
 */
fun removalHint(deviceId: String): String =
    if (Regex("[0-9a-f]{1,32}").matches(deviceId)) "run meterkat devices revoke $deviceId on that computer"
    else "run meterkat devices on that computer and revoke the newest one"

/** An owner link is for the computer the user chose when it shares an address or has the same name. */
fun isSameComputer(existing: ClientRecord, link: PairingConfig): Boolean =
    routesOverlap(existing.routes, link.routes) ||
        (link.name?.takeIf { it.isNotBlank() }?.trim()?.equals(existing.name.trim(), ignoreCase = true) == true)
