package com.sahil.meterkat

import com.sahil.meterkat.ui.DisplayModeInfo
import com.sahil.meterkat.ui.RefreshRate
import org.junit.Assert.assertEquals
import org.junit.Test

class RefreshRateTest {
    private fun mode(id: Int, rate: Float, w: Int = 1084, h: Int = 2412) = DisplayModeInfo(id, w, h, rate)

    @Test
    fun picksTheFastestModeAtTheCurrentResolution() {
        val modes = listOf(mode(0, 60f), mode(1, 120f), mode(2, 90f))
        assertEquals(1, RefreshRate.fastest(mode(0, 60f), modes).id)
    }

    @Test
    fun neverChangesResolution() {
        val modes = listOf(mode(0, 60f), mode(1, 144f, 2168, 4824), mode(2, 90f))
        assertEquals(2, RefreshRate.fastest(mode(0, 60f), modes).id)
    }

    @Test
    fun keepsTheCurrentModeWhenNothingIsFaster() {
        val current = mode(1, 120f)
        assertEquals(current, RefreshRate.fastest(current, listOf(mode(0, 60f), current)))
        assertEquals(current, RefreshRate.fastest(current, emptyList()))
    }
}
