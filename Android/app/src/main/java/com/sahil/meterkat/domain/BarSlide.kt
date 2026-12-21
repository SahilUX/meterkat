package com.sahil.meterkat.domain

/** Physical coordinates preserve displayed item order in RTL too. */
object BarSlide {
    fun item(x: Float, frames: List<ClosedFloatingPointRange<Float>>): Int? =
        frames.indexOfFirst { x.isFinite() && x in it }.takeIf { it >= 0 }

    fun activates(overflow: Boolean, heldMillis: Long, dx: Float, dy: Float): Boolean =
        kotlin.math.abs(dx) >= 8 && kotlin.math.abs(dx) > kotlin.math.abs(dy) &&
            (!overflow || heldMillis >= 350)

    fun edge(x: Float, width: Float, active: Boolean): Int {
        if (!active || width <= 0 || x < 0 || x > width) return 0
        val margin = minOf(32f, width / 4)
        return if (x < margin) -1 else if (x > width - margin) 1 else 0
    }
    fun cancelled(y: Float, height: Float, margin: Float) = y < -margin || y > height + margin
}
