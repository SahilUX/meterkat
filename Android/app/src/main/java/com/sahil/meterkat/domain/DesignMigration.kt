package com.sahil.meterkat.domain

import com.sahil.meterkat.model.UsagePreferences
import com.sahil.meterkat.model.usageJson
import kotlinx.serialization.json.jsonObject

/**
 * The one-time move to the 2026 design. The bars/graphs choice is gone, so a saved `graphs = false`
 * becomes graphs once, and the marker [UsagePreferences.designMigration2026] records that it ran.
 * Used/remaining and per-provider settings are kept as they are.
 */
object DesignMigration {
    const val CURRENT = 1

    fun needed(prefs: UsagePreferences): Boolean = prefs.designMigration2026 < CURRENT

    fun apply(prefs: UsagePreferences): UsagePreferences =
        if (!needed(prefs)) prefs else prefs.copy(graphs = true, designMigration2026 = CURRENT)

    /**
     * Keys older builds saved that this one no longer has. `dynamicColor` was "Use system colours",
     * removed in 2.8.2: the app always uses the brand colours, so a saved value is discarded.
     */
    val RETIRED_KEYS = setOf("dynamicColor")

    /** Whether stored preferences JSON still carries a retired key, so it should be written back once. */
    fun hasRetiredKeys(raw: String): Boolean =
        runCatching { usageJson.parseToJsonElement(raw).jsonObject.keys.any { it in RETIRED_KEYS } }.getOrDefault(false)
}
