package com.sahil.meterkat.domain

import com.sahil.meterkat.model.UsagePreferences

/**
 * The one-time move to the 2026 design. The bars/graphs choice is gone, so a saved `graphs = false`
 * becomes graphs once, and the marker [UsagePreferences.designMigration2026] records that it ran.
 * Used/remaining, the wallpaper-colours choice and per-provider settings are kept as they are.
 */
object DesignMigration {
    const val CURRENT = 1

    fun needed(prefs: UsagePreferences): Boolean = prefs.designMigration2026 < CURRENT

    fun apply(prefs: UsagePreferences): UsagePreferences =
        if (!needed(prefs)) prefs else prefs.copy(graphs = true, designMigration2026 = CURRENT)
}
