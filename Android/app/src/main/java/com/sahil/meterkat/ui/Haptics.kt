package com.sahil.meterkat.ui

import android.os.Build
import android.view.HapticFeedbackConstants
import android.view.View
import com.sahil.meterkat.domain.ChartHaptics

/**
 * The app's haptics. Not for ordinary taps, navigation, scrolling or background events. They play through
 * the view, so the system touch-feedback setting applies and no vibration permission is needed.
 */
object Haptics {
    enum class Event {
        /** Moved to the next discrete value. */
        SELECTION,
        TOGGLE_ON,
        TOGGLE_OFF,
        /** An action took hold: a row picked up or dropped, a pull to refresh. */
        COMMIT,
        /** The result of something the user is waiting on. */
        SUCCESS,
        ERROR,
        /** A destructive action was confirmed. */
        WARNING,
    }

    fun play(view: View, event: Event) {
        view.performHapticFeedback(constant(event, Build.VERSION.SDK_INT))
    }

    internal fun constant(event: Event, sdk: Int): Int {
        val api30 = sdk >= Build.VERSION_CODES.R
        val api34 = sdk >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE
        return when (event) {
            Event.SELECTION -> if (api34) HapticFeedbackConstants.SEGMENT_TICK else HapticFeedbackConstants.CLOCK_TICK
            Event.TOGGLE_ON -> if (api34) HapticFeedbackConstants.TOGGLE_ON else HapticFeedbackConstants.CLOCK_TICK
            Event.TOGGLE_OFF -> if (api34) HapticFeedbackConstants.TOGGLE_OFF else HapticFeedbackConstants.CLOCK_TICK
            Event.COMMIT -> if (api30) HapticFeedbackConstants.GESTURE_END else HapticFeedbackConstants.VIRTUAL_KEY
            Event.SUCCESS -> if (api30) HapticFeedbackConstants.CONFIRM else HapticFeedbackConstants.LONG_PRESS
            Event.ERROR -> if (api30) HapticFeedbackConstants.REJECT else HapticFeedbackConstants.LONG_PRESS
            Event.WARNING -> HapticFeedbackConstants.LONG_PRESS
        }
    }
}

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
