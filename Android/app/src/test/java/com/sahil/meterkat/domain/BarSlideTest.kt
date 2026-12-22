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
        assertEquals(0, BarSlide.item(70f, 100f, listOf(50f..100f, 0f..49f)))
        assertNull(BarSlide.item(Float.NaN, 100f, listOf(0f..44f)))
        assertNull(BarSlide.item(10f, 100f, emptyList()))
        assertEquals(-1, BarSlide.edge(1f, 200f))
        assertEquals(-1, BarSlide.edge(-10f, 200f))
        assertEquals(1, BarSlide.edge(210f, 200f))
        assertEquals(0, BarSlide.edge(100f, 200f))
        assertTrue(BarSlide.cancelled(-25f, 44f, 24f))
    }
    @Test fun gapsPickTheNearestItem() {
        assertEquals(0, BarSlide.item(48.5f, 98f, listOf(0f..48f, 50f..98f)))
        assertEquals(1, BarSlide.item(49.5f, 98f, listOf(0f..48f, 50f..98f)))
        assertEquals(1, BarSlide.item(130f, 98f, listOf(0f..48f, 50f..98f)))
    }
}
