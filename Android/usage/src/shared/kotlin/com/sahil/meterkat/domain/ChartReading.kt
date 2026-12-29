package com.sahil.meterkat.domain

import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/**
 * What the graph reads at a time under the finger. Points are `(epoch seconds, used percent)`:
 * [actual] ends at Now, and [forecast] starts there or is empty.
 */
class ChartReading(
    private val actual: List<Pair<Double, Double>>,
    private val forecast: List<Pair<Double, Double>>,
    private val cycle: ClosedFloatingPointRange<Double>? = null,
) {
    /** Without a forecast there is nothing to read after Now. */
    fun clamp(time: Double): Double = if (forecast.isEmpty()) minOf(time, actual.last().first) else time

    fun usedAt(time: Double): Double {
        val line = if (time > actual.last().first && forecast.isNotEmpty()) forecast else actual
        if (time <= line.first().first) return line.first().second
        for ((a, b) in line.zipWithNext()) {
            if (time > b.first) continue
            val span = b.first - a.first
            return if (span <= 0) b.second else a.second + (b.second - a.second) * (time - a.first) / span
        }
        return line.last().second
    }

    /** The same words as the iPhone: "Dec 24, 2026 at 1:50 PM · 42% used". */
    fun label(time: Double, remaining: Boolean, zone: ZoneId = ZoneId.systemDefault()): String {
        val date = FORMAT.withZone(zone).format(Instant.ofEpochSecond(time.toLong()))
        val shown = String.format(java.util.Locale.US, "%.0f%%", ShownValue.of(usedAt(time), remaining))
        val usage = "$shown ${if (remaining) "left" else "used"}"
        val share = cycle?.let { timeShare(time - it.start, it.endInclusive - it.start, remaining) }
        val outlook = "Forecast".takeIf { forecast.isNotEmpty() && time > actual.last().first }
        return listOfNotNull(date, outlook, usage, share).joinToString(" · ")
    }

    companion object {
        fun timeShare(elapsed: Double, length: Double, remaining: Boolean): String? {
            if (!elapsed.isFinite() || !length.isFinite() || length <= 0) return null
            val fraction = (elapsed / length).coerceIn(0.0, 1.0)
            val unit = when (length) {
                18_000.0 -> "5 hours"
                86_400.0 -> "day"
                604_800.0 -> "week"
                in (28 * 86_400.0)..(31 * 86_400.0) -> "month"
                else -> "window"
            }
            val percent = if (remaining) (1 - fraction) * 100 else fraction * 100
            val shown = String.format(java.util.Locale.US, "%.0f%%", percent)
            return "$shown of $unit ${if (remaining) "left" else "passed"}"
        }

        /**
         * The forecast line from Now to the reset, the iPhone's: it stops rising at the limit, or
         * where usage already is past it.
         */
        fun forecast(
            now: Double,
            used: Double,
            reset: Double,
            runsOutAt: Double?,
            projectedAtReset: Double,
        ): List<Pair<Double, Double>> =
            when {
                used >= 100 -> listOf(now to used, reset to used)
                runsOutAt == null -> listOf(now to used, reset to projectedAtReset.coerceAtLeast(0.0))
                runsOutAt > now && runsOutAt < reset -> listOf(now to used, runsOutAt to 100.0, reset to 100.0)
                else -> listOf(now to used, reset to 100.0)
            }

        private val FORMAT: DateTimeFormatter = DateTimeFormatter.ofPattern("MMM d, yyyy 'at' h:mm a")
    }
}
