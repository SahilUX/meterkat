package com.sahil.meterkat.domain

/**
 * Pure selection policy for haptic ticks while scrubbing a usage graph. A step is a sample, a
 * landmark, or 1% of the plot width. Suppressed steps are consumed too: holding still never
 * produces a delayed tick. Mirrors `ChartHaptics` in the Apple apps.
 */
class ChartHaptics {
    enum class Tick { SELECTION, NOTABLE }

    private var previous: Double? = null
    private var lastTick: Double? = null

    /** Moves the selection to [step] (null when the inspection ended) at [time] seconds. */
    fun update(step: Double?, notable: Boolean = false, time: Double): Tick? {
        if (step == null || !step.isFinite()) {
            previous = null
            return null
        }
        val first = previous == null
        if (previous == step) return null
        previous = step
        if (first && !notable) return null
        if (!time.isFinite()) return null
        if (lastTick?.let { time - it < MIN_INTERVAL } == true) return null
        lastTick = time
        return if (notable) Tick.NOTABLE else Tick.SELECTION
    }

    companion object {
        /** At most about 30 ticks per second. */
        const val MIN_INTERVAL = 1.0 / 30

        /** The step nearest [position]: a landmark, a sample or a point on a 1% grid. */
        fun step(
            position: Double,
            range: ClosedFloatingPointRange<Double>,
            samples: List<Double>,
            notable: List<Double>,
        ): Double? {
            if (!position.isFinite() || !range.start.isFinite() || !range.endInclusive.isFinite() ||
                range.endInclusive <= range.start
            ) return null
            val clamped = position.coerceIn(range.start, range.endInclusive)
            val span = range.endInclusive - range.start
            val grid = range.start + Math.round((clamped - range.start) / span * 100) / 100.0 * span
            return (notable + samples + grid)
                .filter { it.isFinite() && it in range }
                .minByOrNull { Math.abs(it - clamped) }
        }
    }
}
