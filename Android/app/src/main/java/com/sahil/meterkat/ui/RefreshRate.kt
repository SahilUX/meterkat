package com.sahil.meterkat.ui

import android.app.Activity
import android.os.Build
import android.view.Display

/** One entry of `Display.supportedModes`, reduced to what the choice needs. */
data class DisplayModeInfo(val id: Int, val width: Int, val height: Int, val refreshRate: Float)

object RefreshRate {
    /**
     * The fastest mode with the same resolution as [current], or [current] itself when none is
     * faster. Never changes the resolution, since that would resize the window.
     */
    fun fastest(current: DisplayModeInfo, supported: List<DisplayModeInfo>): DisplayModeInfo =
        supported
            .filter { it.width == current.width && it.height == current.height }
            .maxByOrNull { it.refreshRate }
            ?.takeIf { it.refreshRate > current.refreshRate }
            ?: current

    /**
     * Asks the system for the display's fastest refresh rate while this window is on screen. An
     * app that states no preference runs at the system's idle rate (60 Hz on many panels, even with
     * the phone set to smooth). The request is only a vote: the user's refresh-rate setting, battery
     * saver and thermal limits still win, so it can't force more than they allow.
     */
    @Suppress("DEPRECATION")
    fun requestHighest(activity: Activity) {
        val display: Display =
            (if (Build.VERSION.SDK_INT >= 30) activity.display else null)
                ?: activity.windowManager.defaultDisplay
                ?: return
        val toInfo = { m: Display.Mode ->
            DisplayModeInfo(m.modeId, m.physicalWidth, m.physicalHeight, m.refreshRate)
        }
        // Even when the current mode is already the fastest, the vote is what keeps it there.
        val target = fastest(toInfo(display.mode), display.supportedModes.map(toInfo))
        val window = activity.window
        val attrs = window.attributes
        if (attrs.preferredDisplayModeId == target.id && attrs.preferredRefreshRate == target.refreshRate) return
        window.attributes =
            attrs.apply {
                preferredDisplayModeId = target.id
                preferredRefreshRate = target.refreshRate
            }
    }
}
