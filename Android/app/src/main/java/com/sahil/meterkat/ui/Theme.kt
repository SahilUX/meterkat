package com.sahil.meterkat.ui

import android.app.Activity
import android.content.ContextWrapper
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.SideEffect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.core.view.WindowCompat

/** Provider logos only. Text and graphs retain the Meterkat ink palette. */
fun providerColor(id: String, dark: Boolean = false): Color =
    Color(com.sahil.meterkat.brand.providerLogoArgb(id, dark))

/** Compact approximation of the Google spark's blue/red gradient. */
fun providerLogoColors(id: String, dark: Boolean): List<Color> =
    if (id == "gemini") listOf(providerColor(id, dark), Color(0xFFEA4335))
    else listOf(providerColor(id, dark))

/** Meterkat's own black, white and amber, light or dark with the system. */
@Composable
fun MeterkatTheme(content: @Composable () -> Unit) {
    val dark = isSystemInDarkTheme()
    val view = LocalView.current
    SideEffect {
        var owner = view.context
        while (owner is ContextWrapper && owner !is Activity) owner = owner.baseContext
        (owner as? Activity)?.let { activity ->
            WindowCompat.getInsetsController(activity.window, view).apply {
                isAppearanceLightStatusBars = !dark
                isAppearanceLightNavigationBars = !dark
            }
        }
    }
    val largeText = LocalDensity.current.fontScale >= LARGE_TEXT_SCALE
    CompositionLocalProvider(LocalChartFeedback provides { ChartFeedback.perform(view, it) }) {
        MeterkatContentTheme(dark, meterkatTypography(largeText), content)
    }
}
