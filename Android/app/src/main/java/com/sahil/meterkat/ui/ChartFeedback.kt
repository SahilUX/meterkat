package com.sahil.meterkat.ui

import android.os.Build
import android.view.HapticFeedbackConstants
import android.view.View
import com.sahil.meterkat.domain.ChartHaptics

/**
 * Plays a scrub tick through the view, so the system touch-feedback setting applies (no
 * FLAG_IGNORE_GLOBAL_SETTING). On a device without a vibrator it does nothing.
 */
object ChartFeedback {
    fun perform(view: View, tick: ChartHaptics.Tick) {
        view.performHapticFeedback(constant(tick, Build.VERSION.SDK_INT))
    }

    internal fun constant(tick: ChartHaptics.Tick, sdk: Int): Int = when (tick) {
        ChartHaptics.Tick.SELECTION ->
            if (sdk >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) HapticFeedbackConstants.SEGMENT_TICK
            else HapticFeedbackConstants.CLOCK_TICK
        ChartHaptics.Tick.NOTABLE ->
            if (sdk >= Build.VERSION_CODES.R) HapticFeedbackConstants.CONFIRM
            else HapticFeedbackConstants.LONG_PRESS
    }
}
