package com.sahil.meterkat.widget

import com.sahil.meterkat.model.UsageWindow
import com.sahil.meterkat.model.instant
import java.time.Instant

internal fun currentWidgetPoints(window: UsageWindow, points: List<List<Double>>, now: Instant): List<List<Double>> {
    val reset = instant(window.resetsAt)
    // A passed reset makes the cached history belong to the previous cycle.
    if (reset != null && reset <= now) return emptyList()
    val start = reset?.let { end -> window.windowSeconds?.takeIf { it > 0 }?.let { end.minusSeconds(it) } }
    return points.filter { it.size >= 2 && it[0].isFinite() && it[1].isFinite() && it[0] <= now.epochSecond && (start == null || it[0] >= start.epochSecond) }.sortedBy { it[0] }
}
