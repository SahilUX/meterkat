package com.sahil.meterkat.domain

import com.sahil.meterkat.model.UsagePreferences

/** What Android's battery settings let Meterkat do in the background. */
enum class BackgroundUse(val status: String, val warning: String?) {
    Unrestricted("Unrestricted", null),
    Limited(
        "Limited to save battery",
        "Android's battery settings can delay alerts and widgets. Let Meterkat run in the background to keep them on time.",
    ),
    Off(
        "Off",
        "Background use is off for Meterkat, so alerts and widgets wait until you open it. In Android's settings, choose Battery, then Unrestricted.",
    );

    companion object {
        /** Switching background use off wins over the battery exemption. */
        fun of(exempt: Boolean, restricted: Boolean): BackgroundUse =
            when {
                restricted -> Off
                exempt -> Unrestricted
                else -> Limited
            }

        /** Whether anything here works in the background: an alert that is on, or a placed widget. */
        fun matters(preferences: UsagePreferences, hasWidgets: Boolean): Boolean =
            hasWidgets ||
                preferences.providers.values.any { it.enabled && (it.limitAlerts || it.resetWindows.isNotEmpty()) }
    }
}
