package com.sahil.meterkat.domain

import com.sahil.meterkat.model.MeterkatState

/** What the Usage page shows first. */
enum class StartScreen {
    /** Saved clients and settings are still being read: show neither onboarding nor usage. */
    Loading,
    /** Nothing is paired and no sample data is on: offer to pair. */
    Onboarding,
    /** A paired client (its cached snapshot first), or the sample data. */
    Usage,
}

/**
 * Decides the first screen. "No clients" counts as "not paired" only after storage has loaded, so
 * a paired phone never shows onboarding while its saved clients are still being read. Sample data
 * (demo mode) is always usage.
 */
fun startScreen(state: MeterkatState, demo: Boolean): StartScreen =
    when {
        demo -> StartScreen.Usage
        !state.loaded -> StartScreen.Loading
        state.clients.isEmpty() -> StartScreen.Onboarding
        else -> StartScreen.Usage
    }
