package com.sahil.meterkat.domain

import kotlin.math.roundToLong

/**
 * The one spoken sentence for a usage graph, for TalkBack. For example "Claude, weekly limit, 68
 * percent used, resets in 3 days, updated 10 minutes ago". Pure, so it is unit tested.
 */
object ChartSummary {
    /** The legend line shown once per screen. */
    const val LEGEND = "Solid: so far · Dashed: forecast · Dotted: even pace"

    /**
     * @param shown the value on screen: used, or remaining in remaining mode.
     * @param resetsInSeconds null when no reset time is known; zero or less when it has passed.
     * @param updatedAgoSeconds null when the freshness is unknown.
     */
    fun spoken(
        providerName: String?,
        windowTitle: String,
        shown: Double,
        remaining: Boolean,
        resetsInSeconds: Long?,
        updatedAgoSeconds: Long?,
        hasHistory: Boolean = true,
    ): String {
        val parts = mutableListOf<String>()
        providerName?.takeIf { it.isNotBlank() }?.let { parts += it }
        parts += windowTitle.lowercase()
        parts += "${shown.roundToLong()} percent ${if (remaining) "remaining" else "used"}"
        resetsInSeconds?.let { parts += if (it <= 0) "this window has reset" else "resets in ${duration(it)}" }
        updatedAgoSeconds?.let { parts += "updated ${if (it < 60) "just now" else "${duration(it)} ago"}" }
        if (!hasHistory) parts += "not enough history yet"
        return parts.joinToString(", ")
    }

    /** "3 days", "1 hour", "10 minutes": the largest sensible unit, rounded down. */
    fun duration(seconds: Long): String {
        val s = seconds.coerceAtLeast(0)
        fun unit(n: Long, word: String) = "$n $word${if (n == 1L) "" else "s"}"
        return when {
            s >= 2 * 86_400 -> unit(s / 86_400, "day")
            s >= 3_600 -> unit(s / 3_600, "hour")
            else -> unit(maxOf(s / 60, 1), "minute")
        }
    }
}

/** The vertical scale of a usage graph. */
object ChartScale {
    /** The scale never shrinks below the 100% limit and grows to the highest value, up to 200%. */
    fun max(highestUsed: Double): Double = if (highestUsed.isFinite()) highestUsed.coerceIn(100.0, 200.0) else 100.0
}
