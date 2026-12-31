package com.sahil.meterkat.ui

import androidx.compose.animation.ContentTransform
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.FastOutLinearInEasing
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.ui.unit.IntOffset
import com.sahil.meterkat.model.providerNames

/*
 * The app keeps its position in a single page id: "usage" and "settings" are the two tabs.
 * Settings opens "clients", "providers", "alerts", "display", "about" and "guide". Clients opens
 * "client:<id>", which opens "devices:<id>". Providers opens "provider:<id>", and Alerts opens
 * "alerts:<id>"; a provider page opens the same alerts as "provider-alerts:<id>", whose Back returns to
 * that provider page. A provider with several accounts also opens "account:<identityKey>". These helpers turn
 * that into a stack for back navigation and for the page transitions.
 */

/** The page that Back returns to. */
internal fun previousPage(page: String): String =
    when {
        page.startsWith("devices:") -> "client:" + page.substringAfter(':')
        page.startsWith("client:") -> "clients"
        page.startsWith("provider:") -> "providers"
        page.startsWith("alerts:") -> "alerts"
        page.startsWith("provider-alerts:") -> "provider:" + page.substringAfter(':')
        page.startsWith("account:") -> "provider:" + page.substringAfter(':').substringBefore('|')
        page == "settings" -> "usage"
        else -> "settings"
    }

/**
 * How deep a page sits: the tabs are 0, what Settings opens is 1, a client, provider or provider's
 * alerts is 2, and what those open is 3.
 */
internal fun pageDepth(page: String): Int =
    when {
        page == "usage" || page == "settings" -> 0
        page.startsWith("devices:") || page.startsWith("provider-alerts:") || page.startsWith("account:") -> 3
        page.startsWith("client:") || page.startsWith("provider:") || page.startsWith("alerts:") -> 2
        else -> 1
    }

/** The header title. [clientName] names a paired client by id, for "client:<id>". */
internal fun pageTitle(page: String, clientName: (String) -> String? = { null }): String =
    when {
        page == "usage" -> "Meterkat"
        page == "settings" -> "Settings"
        page == "clients" -> "Clients"
        page.startsWith("client:") -> clientName(page.substringAfter(':')) ?: "Client"
        page.startsWith("devices:") -> "Devices"
        page == "providers" -> "Providers"
        page == "alerts" -> "Alerts"
        page == "display" -> "Appearance"
        page == "about" -> "About"
        page.startsWith("account:") -> "Account"
        page.startsWith("provider:") -> providerNames[page.substringAfter(':')] ?: "Provider"
        page.startsWith("alerts:") || page.startsWith("provider-alerts:") -> providerNames[page.substringAfter(':')]?.let { "$it alerts" } ?: "Alerts"
        else -> "Setup"
    }

// Material 3 motion: a shared-axis move takes the "medium2" duration, 300 ms. The outgoing page
// fades out in the first 90 ms and the incoming one fades in over the remaining 210 ms.
private const val MOVE_MS = 300
private const val FADE_OUT_MS = 90
private const val FADE_IN_MS = MOVE_MS - FADE_OUT_MS
private const val FADE_THROUGH_START_SCALE = 0.92f
private val StandardEasing = CubicBezierEasing(0.2f, 0f, 0f, 1f)

/**
 * The animation between two pages. Opening a page slides the old one out toward the start edge and
 * the new one in from the end edge (the reverse when going back); the move is [slidePx] long and
 * negative in a right-to-left layout. Switching between the tabs fades through instead, because
 * they are peers and there is no direction to show.
 */
internal fun pageTransition(from: String, to: String, slidePx: Int): ContentTransform {
    val fromDepth = pageDepth(from)
    val toDepth = pageDepth(to)
    return when {
        toDepth > fromDepth -> sharedAxis(forward = true, slidePx)
        toDepth < fromDepth -> sharedAxis(forward = false, slidePx)
        else -> fadeThrough()
    }
}

/**
 * The shared-axis move between two steps of one flow, such as onboarding: going [forward] the old
 * step leaves toward the start edge and the new one arrives from the end edge; back is the reverse.
 */
internal fun sharedAxis(forward: Boolean, slidePx: Int): ContentTransform {
    val slide = tween<IntOffset>(MOVE_MS, easing = StandardEasing)
    val enter = if (forward) slidePx else -slidePx
    return (slideInHorizontally(slide) { enter } + fadeInLate()) togetherWith
        (slideOutHorizontally(slide) { -enter } + fadeOutEarly())
}

private fun fadeInLate() = fadeIn(tween(FADE_IN_MS, delayMillis = FADE_OUT_MS, easing = LinearOutSlowInEasing))

private fun fadeOutEarly() = fadeOut(tween(FADE_OUT_MS, easing = FastOutLinearInEasing))

private fun fadeThrough(): ContentTransform =
    (fadeInLate() +
        scaleIn(
            tween(FADE_IN_MS, delayMillis = FADE_OUT_MS, easing = StandardEasing),
            initialScale = FADE_THROUGH_START_SCALE,
        )) togetherWith fadeOutEarly()
