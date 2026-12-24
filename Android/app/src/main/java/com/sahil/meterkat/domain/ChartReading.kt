package com.sahil.meterkat.domain

import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/**
 * What the graph reads at a time under the finger. Points are `(epoch seconds, used percent)`:
 * [actual] ends at Now, and [forecast] starts there or is empty.
 */
class ChartReading(private val actual: List<Pair<Double, Double>>, private val forecast: List<Pair<Double, Double>>) {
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
        // A forecast line can be drawn past the limit, but no more than the limit gets used.
        val used = usedAt(time).coerceAtMost(maxOf(100.0, actual.last().second))
        val date = FORMAT.withZone(zone).format(Instant.ofEpochSecond(time.toLong()))
        val shown = String.format(java.util.Locale.US, "%.0f%%", ShownValue.of(used, remaining))
        return "$date · $shown ${if (remaining) "left" else "used"}"
    }

    private companion object {
        val FORMAT: DateTimeFormatter = DateTimeFormatter.ofPattern("MMM d, yyyy 'at' h:mm a")
    }
}
