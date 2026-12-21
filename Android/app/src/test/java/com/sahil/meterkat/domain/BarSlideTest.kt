package com.sahil.meterkat.domain

import org.junit.Assert.*
import org.junit.Test

class BarSlideTest {
    @Test fun arbitration() {
        assertFalse(BarSlide.activates(true, 100, 30f, 1f))
        assertTrue(BarSlide.activates(true, 400, 30f, 1f))
        assertTrue(BarSlide.activates(false, 0, -10f, 1f))
        assertFalse(BarSlide.activates(false, 500, 5f, 20f))
    }
    @Test fun geometry() {
        assertEquals(0, BarSlide.item(70f, listOf(50f..100f, 0f..49f)))
        assertNull(BarSlide.item(Float.NaN, listOf(0f..44f)))
        assertEquals(-1, BarSlide.edge(1f, 200f, true))
        assertEquals(0, BarSlide.edge(1f, 200f, false))
        assertTrue(BarSlide.cancelled(-25f, 44f, 24f))
    }
}
