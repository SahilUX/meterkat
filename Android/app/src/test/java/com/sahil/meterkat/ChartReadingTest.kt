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
    fun `time share follows the reported cycle through an early refill and forecast`() {
        val start = now - 604800 * 0.38
        val reset = start + 604800
        val samples = listOf(now - 3600 to 80.0, now - 1800 to 12.0, now to 42.0)
        val reading = ChartReading(samples, listOf(now to 42.0, reset to 100.0), start..reset)
        assertEquals("Dec 24, 2026 at 1:50 PM · 42% used · 38% of week passed", reading.label(now, false, ZoneOffset.UTC))
        assertEquals("Dec 24, 2026 at 1:50 PM · 58% left · 62% of week left", reading.label(now, true, ZoneOffset.UTC))
        assertEquals("0% of week left", reading.label(reset, true, ZoneOffset.UTC).substringAfterLast(" · "))
        assertEquals(null, ChartReading.timeShare(1.0, 0.0, false))
    }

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
        val reading = ChartReading(actual, ChartReading.forecast(now, 42.0, now + 3600, now + 1200, 160.0))
        assertEquals("Dec 24, 2026 at 1:50 PM · 42% used", reading.label(now, false, ZoneOffset.UTC))
        assertEquals("Dec 24, 2026 at 1:50 PM · 58% left", reading.label(now, true, ZoneOffset.UTC))
        assertEquals("Dec 24, 2026 at 2:50 PM · Forecast · 100% used", reading.label(now + 3600, false, ZoneOffset.UTC))
    }

    @Test
    fun `the forecast stays at the limit once it runs out`() {
        val line = ChartReading.forecast(now, 60.0, now + 3600, now + 1800, 160.0)
        val reading = ChartReading(listOf(now - 60 to 59.0, now to 60.0), line)
        assertEquals(80.0, reading.usedAt(now + 900), 0.001)
        assertEquals(100.0, reading.usedAt(now + 3000), 0.001)
        assertEquals(listOf(now to 112.0, now + 3600 to 112.0), ChartReading.forecast(now, 112.0, now + 3600, null, 150.0))
        assertEquals(listOf(now to 60.0, now + 3600 to 82.0), ChartReading.forecast(now, 60.0, now + 3600, null, 82.0))
    }

    @Test
    fun `an old peak past the limit reads as it was`() {
        val reading = ChartReading(listOf(now - 3600 to 112.0, now to 30.0), emptyList())
        assertEquals("Dec 24, 2026 at 12:50 PM · 112% used", reading.label(now - 3600, false, ZoneOffset.UTC))
    }
}
