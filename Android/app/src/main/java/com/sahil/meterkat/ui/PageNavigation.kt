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
import com.sahil.meterkat.model.providerNames

/*
 * The app keeps its position in a single page id: "usage" and "settings" are the two tabs,
 * "clients", "display" and "provider:<id>" open from Settings, and "devices:<client>" opens from
 * Clients. These helpers turn that into a stack for back navigation and for the page transitions.
 */

/** The page that Back returns to. */
internal fun previousPage(page: String): String =
    when {
        page.startsWith("devices:") -> "clients"
        page == "settings" -> "usage"
        else -> "settings"
    }

/** How deep a page sits: the tabs are 0, what they open is 1, and Devices is 2. */
internal fun pageDepth(page: String): Int =
    when {
        page == "usage" || page == "settings" -> 0
        page.startsWith("devices:") -> 2
        else -> 1
    }

internal fun pageTitle(page: String): String =
    when {
        page == "usage" -> "Meterkat"
        page == "settings" -> "Settings"
        page == "clients" -> "Clients"
        page.startsWith("devices:") -> "Devices"
        page == "display" -> "Display"
        page.startsWith("provider:") -> providerNames[page.substringAfter(':')] ?: "Provider"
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
    val fadeIn = fadeIn(tween(FADE_IN_MS, delayMillis = FADE_OUT_MS, easing = LinearOutSlowInEasing))
    val fadeOut = fadeOut(tween(FADE_OUT_MS, easing = FastOutLinearInEasing))
    val slide = tween<androidx.compose.ui.unit.IntOffset>(MOVE_MS, easing = StandardEasing)
    val enterSlide = { px: Int -> slideInHorizontally(slide) { px } }
    val exitSlide = { px: Int -> slideOutHorizontally(slide) { px } }
    val fromDepth = pageDepth(from)
    val toDepth = pageDepth(to)
    return when {
        toDepth > fromDepth -> (enterSlide(slidePx) + fadeIn) togetherWith (exitSlide(-slidePx) + fadeOut)
        toDepth < fromDepth -> (enterSlide(-slidePx) + fadeIn) togetherWith (exitSlide(slidePx) + fadeOut)
        else ->
            (fadeIn +
                scaleIn(
                    tween(FADE_IN_MS, delayMillis = FADE_OUT_MS, easing = StandardEasing),
                    initialScale = FADE_THROUGH_START_SCALE,
                )) togetherWith fadeOut
    }
}
