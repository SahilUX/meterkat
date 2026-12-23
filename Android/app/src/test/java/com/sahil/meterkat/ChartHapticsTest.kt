package com.sahil.meterkat

import com.sahil.meterkat.domain.ChartHaptics
import com.sahil.meterkat.domain.ChartHaptics.Tick
import org.junit.Assert.*
import org.junit.Test

class ChartHapticsTest {
    @Test
    fun initialSelectionIsSilentAndRepeatedStepDoesNotTick() {
        val policy = ChartHaptics()
        assertNull(policy.update(1.0, time = 0.0))
        assertEquals(Tick.SELECTION, policy.update(2.0, time = 0.1))
        assertNull(policy.update(2.0, time = 1.0))
        assertEquals(Tick.SELECTION, policy.update(1.0, time = 2.0))
    }

    @Test
    fun landmarksIncludingFirstTouch() {
        val policy = ChartHaptics()
        assertEquals(Tick.NOTABLE, policy.update(50.0, notable = true, time = 0.0))
        assertNull(policy.update(50.0, notable = true, time = 1.0))
        assertEquals(Tick.NOTABLE, policy.update(75.0, notable = true, time = 2.0))
        assertEquals(Tick.NOTABLE, policy.update(100.0, notable = true, time = 3.0))
    }

    @Test
    fun throttleConsumesSkippedStepsAndAppliesToLandmarks() {
        val policy = ChartHaptics()
        assertEquals(Tick.NOTABLE, policy.update(0.0, notable = true, time = 0.0))
        assertNull(policy.update(1.0, time = 0.01))
        assertNull(policy.update(2.0, notable = true, time = 0.02))
        assertNull(policy.update(2.0, notable = true, time = 1.0))
        assertEquals(Tick.SELECTION, policy.update(3.0, time = 1.0))
    }

    @Test
    fun endRestartsInspectionWithoutResettingThrottle() {
        val policy = ChartHaptics()
        assertEquals(Tick.NOTABLE, policy.update(0.0, notable = true, time = 0.0))
        assertNull(policy.update(null, time = 0.01))
        assertNull(policy.update(0.0, notable = true, time = 0.02))
        assertNull(policy.update(null, time = 1.0))
        assertNull(policy.update(1.0, time = 1.0))
        assertEquals(Tick.SELECTION, policy.update(2.0, time = 1.1))
    }

    @Test
    fun nonFiniteStepsAndTimesNeverTick() {
        val policy = ChartHaptics()
        assertNull(policy.update(Double.NaN, notable = true, time = 0.0))
        assertNull(policy.update(1.0, notable = true, time = Double.NaN))
    }

    @Test
    fun stepUsesSamplesLandmarksAndUniformGrid() {
        val range = 0.0..1000.0
        assertEquals(123.0, ChartHaptics.step(122.0, range, listOf(123.0), emptyList())!!, 0.0)
        assertEquals(455.0, ChartHaptics.step(456.0, range, emptyList(), listOf(455.0))!!, 0.0)
        assertEquals(330.0, ChartHaptics.step(331.0, range, emptyList(), emptyList())!!, 1e-9)
        assertEquals(1000.0, ChartHaptics.step(1100.0, range, emptyList(), listOf(1000.0))!!, 0.0)
        assertNull(ChartHaptics.step(Double.NaN, range, emptyList(), emptyList()))
        assertNull(ChartHaptics.step(1.0, 5.0..5.0, emptyList(), emptyList()))
    }

    @Test
    fun fastSwipeNeverExceedsThirtyTicksPerSecond() {
        val policy = ChartHaptics()
        var ticks = 0
        for (index in 0 until 1000) {
            if (policy.update(index.toDouble(), notable = true, time = index / 1000.0) != null) ticks++
        }
        assertTrue(ticks <= 30)
    }
}

class HapticsTest {
    @Test
    fun everyEventHasAConstantOnOldAndNewAndroid() {
        val constant = com.sahil.meterkat.ui.Haptics::constant
        val event = com.sahil.meterkat.ui.Haptics.Event.entries
        assertEquals(event.size, event.map { constant(it, 34) }.toSet().size)
        // CONFIRM and REJECT are API 30; the toggles and SEGMENT_TICK are API 34.
        assertTrue(event.none { constant(it, 29) >= android.view.HapticFeedbackConstants.GESTURE_START })
        assertEquals(android.view.HapticFeedbackConstants.REJECT, constant(com.sahil.meterkat.ui.Haptics.Event.ERROR, 30))
    }
}

class ChartFeedbackTest {
    @Test
    fun usesNewestConstantsAndFallsBack() {
        val select = com.sahil.meterkat.ui.ChartFeedback::constant
        assertEquals(android.view.HapticFeedbackConstants.SEGMENT_TICK, select(Tick.SELECTION, 34))
        assertEquals(android.view.HapticFeedbackConstants.CLOCK_TICK, select(Tick.SELECTION, 33))
        assertEquals(android.view.HapticFeedbackConstants.CONFIRM, select(Tick.NOTABLE, 30))
        assertEquals(android.view.HapticFeedbackConstants.LONG_PRESS, select(Tick.NOTABLE, 29))
    }
}
