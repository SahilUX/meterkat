package com.sahil.meterkat

import com.sahil.meterkat.domain.ChartReading
import java.time.Instant
import java.time.ZoneOffset
import org.junit.Assert.assertEquals
import org.junit.Test

class ChartReadingTest {
    private val now = Instant.parse("2026-12-24T13:50:00Z").epochSecond.toDouble()
    private val actual = listOf(now - 3600 to 20.0, now - 1800 to 30.0, now to 42.0)

    @Test
    fun `reads between two samples`() {
        val reading = ChartReading(actual, emptyList())
        assertEquals(25.0, reading.usedAt(now - 2700), 0.001)
        assertEquals(20.0, reading.usedAt(now - 9999), 0.001)
        assertEquals(42.0, reading.usedAt(now), 0.001)
    }

    @Test
    fun `stops at Now without a forecast`() {
        val reading = ChartReading(actual, emptyList())
        assertEquals(now, reading.clamp(now + 600), 0.0)
        assertEquals(now - 600, reading.clamp(now - 600), 0.0)
    }

    @Test
    fun `follows the forecast after Now`() {
        val reading = ChartReading(actual, listOf(now to 42.0, now + 3600 to 82.0))
        assertEquals(now + 1800, reading.clamp(now + 1800), 0.0)
        assertEquals(62.0, reading.usedAt(now + 1800), 0.001)
    }

    @Test
    fun `the words match the iPhone`() {
        val reading = ChartReading(actual, listOf(now to 42.0, now + 3600 to 160.0))
        assertEquals("Dec 24, 2026 at 1:50 PM · 42% used", reading.label(now, false, ZoneOffset.UTC))
        assertEquals("Dec 24, 2026 at 1:50 PM · 58% left", reading.label(now, true, ZoneOffset.UTC))
        assertEquals("Dec 24, 2026 at 2:50 PM · 100% used", reading.label(now + 3600, false, ZoneOffset.UTC))
    }
}
