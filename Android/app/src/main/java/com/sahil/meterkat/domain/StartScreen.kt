package com.sahil.meterkat.domain

import com.sahil.meterkat.model.MeterkatState

/** What the Usage page shows first. */
enum class StartScreen {
    /** Saved clients and settings are still being read: show neither onboarding nor usage. */
    Loading,
    /** First run: the step-by-step walkthrough, before anything is paired. */
    Onboarding,
    /** Onboarding is over and nothing is paired: the single "Pair your computer" screen. */
    NotPaired,
    /** A paired client (its cached snapshot first), or the sample data. */
    Usage,
}

/**
 * Decides the first screen. "No clients" counts as "not paired" only after storage has loaded, so
 * a paired phone never shows onboarding while its saved clients are still being read. Sample data
 * (demo mode) is always usage.
 *
 * The walkthrough is for a fresh install: no client and [MeterkatState.onboardingDone] false. It
 * is decided once, at launch. A client that gets paired during the walkthrough must not end it
 * (the Providers and Widgets steps are still to come), so the caller passes
 * [walkthroughInProgress] once it has started and clears it when the walkthrough is finished.
 */
fun startScreen(
    state: MeterkatState,
    demo: Boolean,
    walkthroughInProgress: Boolean = false,
): StartScreen =
    when {
        demo -> StartScreen.Usage
        !state.loaded -> StartScreen.Loading
        walkthroughInProgress -> StartScreen.Onboarding
        state.clients.isNotEmpty() -> StartScreen.Usage
        !state.onboardingDone -> StartScreen.Onboarding
        else -> StartScreen.NotPaired
    }
