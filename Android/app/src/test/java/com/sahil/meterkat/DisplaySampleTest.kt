package com.sahil.meterkat

import com.sahil.meterkat.domain.ShownValue
import com.sahil.meterkat.ui.displaySample
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Test

class DisplaySampleTest {
    @Test
    fun sampleShowsBothModesAndMatchesItsHistory() {
        val now = Instant.parse("2026-01-01T12:00:00Z")
        val (provider, window, history) = displaySample(now)
        val series = history.series.single()
        assertEquals(provider.identityKey, series.provider)
        assertEquals(window.id, series.window)
        assertEquals(0.45, window.elapsed(now)!!, 0.0001)
        assertEquals(32.0, ShownValue.of(window.reportedPercent(now), false), 0.0)
        assertEquals(68.0, ShownValue.of(window.reportedPercent(now), true), 0.0)
        assertEquals(0.0, series.points.first()[1], 0.0)
        assertEquals(window.percent, series.points.last()[1], 0.0)
        assertEquals(now.epochSecond.toDouble(), series.points.last()[0], 0.0)
    }
}
