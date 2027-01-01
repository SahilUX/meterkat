package com.sahil.meterkat.model

import java.net.URI
import java.net.URLDecoder
import java.time.Instant
import java.util.Locale
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

val usageJson = Json {
    ignoreUnknownKeys = true
    encodeDefaults = true
}

fun instant(value: String?): Instant? = value?.let { runCatching { Instant.parse(it) }.getOrNull() }

@Serializable
data class UsageSnapshot(
    val generatedAt: String,
    val host: String? = null,
    val companionVersion: String? = null,
    val providers: List<ProviderUsage>,
    /** Stays the same when the computer's addresses change. */
    val companionId: String? = null,
)

@Serializable
data class ProviderUsage(
    val id: String,
    val name: String,
    val plan: String? = null,
    /** The plan's display name ("Ultra", "Pro Max"). Companion 2.5.18+, Claude and Codex only. */
    val planName: String? = null,
    /** True when the companion has never been checked against a real account of this provider. Absent from older companions. */
    val untested: Boolean? = null, // null-tolerant: absent or null means tested
    val account: String? = null,
    val status: String,
    val error: String? = null,
    val fetchedAt: String? = null,
    val windows: List<UsageWindow> = emptyList(),
    val details: List<ProviderDetail> = emptyList(),
    val breakdown: UsageBreakdown? = null,
    val apiCost: ApiCost? = null,
    val stale: Boolean = false,
    /**
     * Sent when [account] is missing or only a label ("work"), which can mean another account on another
     * computer: the same value is the same account, a different one isn't. Companion 2.5.49+.
     */
    val accountIdentity: String? = null,
    /** The name the computer uses, when combining several gave the account another one. Added here, like the next two. */
    val reportedAccount: String? = null,
    /** The account's first name, which [identityKey] keeps when [account] changes. See `AccountNames`. */
    val accountKey: String? = null,
    /** Every name the account has had here, lowercased. */
    val accountNames: List<String> = emptyList(),
    val sourceClientId: String? = null,
    val sourceClientName: String? = null,
    val sourceIsStale: Boolean = false,
    /** The computer reported no account, and `ClientMerge` filled in the only one the others report. */
    val accountIsAssumed: Boolean = false,
    /** The names of the provider's visible accounts when there are several. Set by `ProviderList.displayed`. */
    @kotlinx.serialization.Transient val accountPeers: List<String?>? = null,
    /** Which of [accountPeers] this one is. */
    @kotlinx.serialization.Transient val accountPosition: Int? = null,
) {
    /** The plan as shown: [planName] as written, else [plan] with a capital first letter. */
    val planLabel: String?
        get() =
            planName?.trim()?.takeIf { it.isNotEmpty() }
                ?: plan?.takeIf { it.isNotEmpty() }?.replaceFirstChar(Char::uppercase)

    /**
     * The window a single-limit widget set to [windowId] shows: that window, or for a Claude
     * 5-hour widget on a plan without a session window (Ultra) the weekly limit, as on iPhone.
     */
    fun widgetWindow(windowId: String?): UsageWindow? =
        windows.find { it.id == windowId }
            ?: windows.takeIf { id == "claude" && windowId == "five_hour" && it.none { w -> w.kind == "session" } }
                ?.find { it.id == "weekly" }

    val identityKey: String
        get() =
            "$id|${accountKey ?: account?.trim()?.lowercase(Locale.ROOT)?.takeIf { it.isNotEmpty() } ?: sourceClientId?.let { "unknown@$it" } ?: "unknown"}"

    /** Whether a widget that keeps [key] means this account. */
    fun answersTo(key: String): Boolean = identityKey == key || accountNames.any { "$id|$it" == key }
}

/**
 * Which account each label ("work", "default", or none) means, for accounts sent with an `accountIdentity`.
 * Widgets and settings keep an account by its name, so a name given once stays with its account: whatever
 * order the computers are in, whatever other computers call theirs, and after its computer is unpaired.
 */
@Serializable
data class AccountNames(val accounts: List<Account> = emptyList()) {
    /**
     * [labels] is what each computer that reported it last called it. [names] has every name it has had,
     * lowercased; the first is part of its `identityKey`.
     */
    @Serializable
    data class Account(val provider: String, val identity: String, val labels: Map<String, String>, val names: List<String>)
}

@Serializable
data class UsageWindow(
    val id: String,
    val kind: String = "",
    val label: String,
    val percent: Double,
    val resetsAt: String? = null,
    val windowSeconds: Long? = null,
) {
    fun effectivePercent(now: Instant): Double =
        if (instant(resetsAt)?.let { it <= now } == true) 0.0 else percent.coerceIn(0.0, 100.0)

    /** Like [effectivePercent] but not capped at 100, so graphs and readouts show over-limit usage honestly. */
    fun reportedPercent(now: Instant): Double =
        if (instant(resetsAt)?.let { it <= now } == true) 0.0 else percent.coerceAtLeast(0.0)

    fun elapsed(now: Instant): Double? {
        val reset = instant(resetsAt) ?: return null
        val seconds = windowSeconds?.takeIf { it > 0 } ?: return null
        if (reset <= now) return null
        return (1.0 - (reset.epochSecond - now.epochSecond).toDouble() / seconds).coerceIn(0.0, 1.0)
    }
}

/**
 * "Current session", "Weekly limit", "Monthly limit", "Daily limit", "<model> weekly" and so on:
 * the same titles as the iPhone and Mac apps.
 */
val UsageWindow.title: String
    get() {
        fun generic(period: String) =
            label.lowercase(Locale.ROOT).split(' ').filter { it.isNotEmpty() }.all {
                it.startsWith(period) || it == "limit"
            }
        fun titled(period: String) =
            if (label.contains(period, ignoreCase = true)) label else "$label $period"
        return when {
            id == "five_hour" -> "Current session"
            id == "weekly" -> "Weekly limit"
            id == "monthly" -> if (generic("month")) "Monthly limit" else label
            id == "daily" -> if (generic("da")) "Daily limit" else label
            id == "key_limit" -> "Key credit limit"
            id.startsWith("weekly_") -> titled("weekly")
            id.startsWith("five_hour_") -> "$label session"
            id.startsWith("monthly_") -> titled("monthly")
            id.startsWith("daily_") -> titled("daily")
            else -> label
        }
    }

@Serializable data class ProviderDetail(val label: String, val value: String)

@Serializable
data class UsageBreakdown(
    val title: String,
    val window: String,
    val asOf: String? = null,
    val rows: List<BreakdownRow> = emptyList(),
)

@Serializable data class BreakdownRow(val key: String, val label: String, val percent: Double)

@Serializable
data class ApiCost(
    val weekUSD: Double,
    val monthUSD: Double,
    val weekTokens: Long? = null,
    val monthTokens: Long? = null,
    val priced: Int,
    val unpriced: Int,
    val since: String? = null,
    val estimatedThrough: String? = null,
    val periods: Map<String, CostPeriod>? = null,
    val machines: Int = 1,
)

@Serializable
data class CostPeriod(
    val usd: Double,
    val tokens: Long? = null,
    val input: Long? = null,
    val output: Long? = null,
    val cacheRead: Long? = null,
    val cacheWrite: Long? = null,
    val priced: Int,
    val unpriced: Int,
    val models: List<ModelTokens>? = null,
)

@Serializable data class ModelTokens(val model: String, val tokens: Long, val usd: Double? = null)

@Serializable
data class UsageHistory(
    val generatedAt: String,
    val series: List<UsageSeries> = emptyList(),
    /** The series of a provider's further accounts (companion 2.5.47 and later). */
    val accountSeries: List<UsageSeries> = emptyList(),
)

@Serializable
data class UsageSeries(
    val provider: String,
    val window: String,
    val resetsAt: String? = null,
    val windowSeconds: Long? = null,
    val points: List<List<Double>> = emptyList(),
    val prediction: UsagePredictionData? = null,
    val account: String? = null,
)

@Serializable
data class UsagePredictionData(
    val current: Double,
    val ratePerHour: Double,
    val projectedAtReset: Double,
    val runsOutAt: String? = null,
    val basis: String,
    val trendMinutes: Double,
    /**
     * Set when the provider refilled the allowance before the reset time (companion 2.5.31 and
     * later): the rate counts from here.
     */
    val cycleStartedAt: String? = null,
)

@Serializable data class CompanionRoute(val kind: String, val baseURL: String)

@Serializable
data class PairingConfig(
    val localURL: String? = null,
    val remoteURL: String? = null,
    val token: String = "",
    val name: String? = null,
    val pairingCode: String? = null,
) {
    val routes: List<CompanionRoute>
        get() =
            listOfNotNull(
                    localURL?.let { CompanionRoute("local", it) },
                    remoteURL?.let { CompanionRoute("remote", it) },
                )
                .distinctBy { it.baseURL }
}

@Serializable
data class ClientRecord(
    val id: String,
    val name: String,
    val routes: List<CompanionRoute>,
    val snapshot: UsageSnapshot? = null,
    val history: UsageHistory? = null,
    val lastRoute: CompanionRoute? = null,
    val error: String? = null,
    /** True when the companion refused this phone's token (revoked, or the shared token rotated). */
    val authRejected: Boolean = false,
    /** From GET /v1/me on companions 2.5.0+: "owner", "viewer" or "shared". Null when unknown. */
    val role: String? = null,
    val deviceId: String? = null,
    val platform: String? = null,
    val headless: Boolean? = null,
    val companionVersion: String? = null,
) {
    /** Only an owner device may open the Devices screen. */
    val isOwner: Boolean
        get() = role == "owner"
}

@Serializable
data class ProviderPreferences(
    val enabled: Boolean = true,
    val limitAlerts: Boolean = true,
    val limitThreshold: Double = 80.0,
    val resetWindows: Set<String> = setOf("five_hour"),
)

/** What one account does differently from its provider. */
@Serializable
data class AccountPreferences(
    val shown: Boolean = true,
    /** Its own alerts; null for the provider's. */
    val alerts: ProviderPreferences? = null,
)

@Serializable
data class UsagePreferences(
    val remaining: Boolean = false,
    /** Stored for compatibility. The bars/graphs choice is gone; graphs is the only view. */
    val graphs: Boolean = false,
    /** 1 once the move to the 2026 design has run (see `DesignMigration`). */
    val designMigration2026: Int = 0,
    val providers: Map<String, ProviderPreferences> = emptyMap(),
    /** Provider ids in the order the user dragged them to. Ids left out follow in [providerNames] order. */
    val providerOrder: List<String> = emptyList(),
    val providerSort: ProviderSort = ProviderSort(),
    /** By [ProviderUsage.identityKey], for the accounts that differ from their provider. */
    val accounts: Map<String, AccountPreferences> = emptyMap(),
    /** `identityKey`s in the order the user dragged them to. Others follow in the computer's order. */
    val accountOrder: List<String> = emptyList(),
)

/** How providers are ordered. A [key] from a newer build reads as the user's own order. */
@Serializable
data class ProviderSort(val key: String = MANUAL, val descending: Boolean = false) {
    companion object {
        const val MANUAL = "manual"
        const val NAME = "name"
        const val USAGE_LEFT = "usageLeft"
        const val NEXT_RESET = "nextReset"
    }
}

data class MeterkatState(
    val clients: List<ClientRecord> = emptyList(),
    val providers: List<ProviderUsage> = emptyList(),
    val history: UsageHistory? = null,
    val preferences: UsagePreferences = UsagePreferences(),
    val loading: Boolean = false,
    val error: String? = null,
    val generatedAt: String? = null,
    /**
     * False until the saved clients and settings have been read from storage. An empty
     * [clients] list means "not paired" only once this is true. Only the repository's first
     * state is unloaded; every state built from stored data (or from sample data) is loaded.
     */
    val loaded: Boolean = true,
    /**
     * Whether first-run onboarding has been completed (or a client was paired, which counts).
     * True by default so that a state built anywhere else never shows onboarding by mistake; only
     * the repository reports false, on a fresh install.
     */
    val onboardingDone: Boolean = true,
    /** To be kept and given back to the next `ClientMerge.merge`. */
    val accountNames: AccountNames = AccountNames(),
)

object PairingLinks {
    fun parse(raw: String): PairingConfig {
        val uri = runCatching {
            URI(raw.trim())
        }
            .getOrElse { throw IllegalArgumentException("Paste a valid Meterkat pairing link.") }
        require(
            uri.scheme == "meterkat" &&
                uri.host == "pair" &&
                uri.userInfo == null &&
                uri.port == -1 &&
                uri.fragment == null &&
                uri.path.orEmpty().isEmpty()
        ) {
            "Use a meterkat://pair link from your computer."
        }
        val pairs =
            uri.rawQuery
                .orEmpty()
                .split('&')
                .filter { it.isNotBlank() }
                .map {
                    val fields = it.split('=', limit = 2)
                    require(fields.size == 2) { "The pairing link is incomplete." }
                    URLDecoder.decode(fields[0], "UTF-8") to URLDecoder.decode(fields[1], "UTF-8")
                }
        require(pairs.map { it.first }.distinct().size == pairs.size) {
            "The pairing link has duplicate fields."
        }
        require(pairs.all { it.first in setOf("local", "remote", "token", "code", "name") }) {
            "Generate a current Meterkat pairing link. Legacy links are unsupported."
        }
        val fields = pairs.toMap()
        val token = fields["token"].orEmpty()
        val code = fields["code"]
        require(token.isNotBlank() xor (!code.isNullOrBlank())) { "The pairing link needs exactly one credential." }
        require((token + code.orEmpty()).none { it.isISOControl() }) { "The pairing code is invalid." }
        fun address(key: String): String? =
            fields[key]?.let {
                val address = URI(it)
                require(
                    address.scheme in setOf("http", "https") &&
                        !address.host.isNullOrBlank() &&
                        address.userInfo == null &&
                        address.query == null &&
                        address.fragment == null &&
                        address.path.orEmpty() in setOf("", "/") &&
                        (address.port == -1 || address.port in 1..65535)
                ) {
                    "The $key address is invalid."
                }
                it.trimEnd('/')
            }
        val config = PairingConfig(address("local"), address("remote"), token, fields["name"], code)
        require(config.routes.isNotEmpty()) { "The pairing link needs a local or remote address." }
        return config
    }
}

val providerNames =
    linkedMapOf(
        "claude" to "Claude",
        "openai" to "ChatGPT",
        "opencode" to "OpenCode",
        "openrouter" to "OpenRouter",
        "copilot" to "Copilot",
        "gemini" to "Gemini",
        "cursor" to "Cursor",
        "zai" to "Z.ai",
        "kimi" to "Moonshot Kimi",
        "minimax" to "MiniMax",
        "bailian" to "Alibaba Coding Plan",
        "deepseek" to "DeepSeek API",
        "tokenharbor" to "Token Harbor",
        "antigravity" to "Antigravity",
    )
/** Providers the companion reads an API key or token for, rather than an app's login. */
val keyUsesApiKey = setOf("openrouter", "zai", "deepseek", "tokenharbor")
val providerSlots =
    mapOf(
        "claude" to listOf("five_hour", "weekly", "weekly_fable"),
        "openai" to listOf("five_hour", "weekly"),
        "opencode" to listOf("five_hour", "weekly", "monthly"),
        "openrouter" to listOf("daily"),
        "copilot" to listOf("monthly"),
        "gemini" to listOf("daily"),
        "cursor" to listOf("weekly", "monthly"),
        "zai" to listOf("five_hour", "weekly", "monthly"),
        "kimi" to listOf("five_hour", "weekly", "monthly"),
        "minimax" to listOf("five_hour", "weekly"),
        "bailian" to listOf("five_hour", "weekly", "monthly"),
        "deepseek" to emptyList(),
        "tokenharbor" to listOf("weekly"),
        "antigravity" to listOf("five_hour", "weekly"),
    )
