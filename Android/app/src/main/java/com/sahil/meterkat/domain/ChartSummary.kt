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
        parts += windowName(windowTitle)
        parts += "${shown.coerceAtLeast(0.0).roundToLong()} percent ${if (remaining) "remaining" else "used"}"
        resetsInSeconds?.let { parts += if (it <= 0) "this window has reset" else "resets in ${duration(it)}" }
        updatedAgoSeconds?.let { parts += "updated ${if (it < 60) "just now" else "${duration(it)} ago"}" }
        if (!hasHistory) parts += "not enough history yet"
        return parts.joinToString(", ")
    }

    /**
     * "3 days", "1 day 4 hours", "2 hours 14 minutes", "1 hour", "12 minutes", as the Apple apps
     * say it. Two days or more drop the hours, as nobody plans that finely by ear.
     */
    fun duration(seconds: Long): String {
        val total = seconds.coerceAtLeast(0)
        val days = total / 86_400
        val hours = total % 86_400 / 3_600
        val minutes = total % 3_600 / 60
        fun unit(n: Long, word: String) = "$n $word${if (n == 1L) "" else "s"}"
        return when {
            days >= 2 -> unit(days, "day")
            days == 1L -> if (hours > 0) "1 day ${unit(hours, "hour")}" else "1 day"
            hours > 0 -> if (minutes > 0) "${unit(hours, "hour")} ${unit(minutes, "minute")}" else unit(hours, "hour")
            else -> unit(maxOf(minutes, 1), "minute")
        }
    }

    private val genericWindows = setOf("Current", "Weekly", "Monthly", "Daily", "Free", "Key")

    /**
     * Generic window titles read mid-sentence in lower case ("weekly limit"); ones led by a model
     * name ("Fable weekly") keep their case.
     */
    fun windowName(title: String): String {
        val first = title.substringBefore(' ')
        return if (first in genericWindows) title.replaceFirstChar { it.lowercase() } else title
    }
}

/** The vertical scale of a usage graph. */
object ChartScale {
    /** The scale never shrinks below the 100% limit and grows to the highest value. */
    fun max(highestUsed: Double): Double = if (highestUsed.isFinite()) highestUsed.coerceAtLeast(100.0) else 100.0
}

/** What a window's number reads in each mode. Remaining never goes below zero. */
object ShownValue {
    /** The value on screen: used (which may pass 100), or what is left, floored at 0. */
    fun of(used: Double, remaining: Boolean): Double =
        if (remaining) (100 - used).coerceIn(0.0, 100.0) else used.coerceAtLeast(0.0)

    /**
     * Where a used percentage sits on the graph's vertical scale ([scaleMax] is at least 100). In
     * remaining mode the plot runs 100% down to 0%, so a reading past the limit floors at 0.
     */
    fun plotted(used: Double, remaining: Boolean, scaleMax: Double): Double =
        if (remaining) (100 - used).coerceIn(0.0, 100.0) else used.coerceIn(0.0, scaleMax)
}
