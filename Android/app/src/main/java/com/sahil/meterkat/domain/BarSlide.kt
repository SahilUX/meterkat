package com.sahil.meterkat.domain

/** Physical coordinates preserve displayed item order in RTL too. */
object BarSlide {
    /** The item nearest the finger, held inside the bar: gaps and the margins around it pick a neighbour. */
    fun item(x: Float, width: Float, frames: List<ClosedFloatingPointRange<Float>>): Int? {
        if (!x.isFinite() || width <= 0) return null
        val inside = x.coerceIn(0f, width)
        return frames.indices.minByOrNull { maxOf(frames[it].start - inside, inside - frames[it].endInclusive, 0f) }
    }

    fun activates(overflow: Boolean, heldMillis: Long, dx: Float, dy: Float): Boolean =
        kotlin.math.abs(dx) >= 8 && kotlin.math.abs(dx) > kotlin.math.abs(dy) &&
            (!overflow || heldMillis >= 350)

    /** -1 or 1 near or past the left or right end of the bar, else 0. */
    fun edge(x: Float, width: Float): Int {
        if (!x.isFinite() || width <= 0) return 0
        val margin = minOf(32f, width / 4)
        return if (x < margin) -1 else if (x > width - margin) 1 else 0
    }
    fun cancelled(y: Float, height: Float, margin: Float) = y < -margin || y > height + margin
}
