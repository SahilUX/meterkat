package com.sahil.meterkat.ui

import android.app.Activity
import android.content.ContextWrapper
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.text.selection.LocalTextSelectionColors
import androidx.compose.foundation.text.selection.TextSelectionColors
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.core.view.WindowCompat

/** One accent. Amber is a fill (selected provider, notices, the "now" point), never text. */
val Amber = Color(0xFFFFB000)

/** Text and icons on amber. White on amber is forbidden. */
val OnAmber = Color(0xFF111111)

/** Provider logos only. Text and graphs retain the Meterkat ink palette. */
fun providerColor(id: String, dark: Boolean = false): Color =
    Color(com.sahil.meterkat.brand.providerLogoArgb(id, dark))

/** Compact approximation of the Google spark's blue/red gradient. */
fun providerLogoColors(id: String, dark: Boolean): List<Color> =
    if (id == "gemini") listOf(providerColor(id, dark), Color(0xFFEA4335))
    else listOf(providerColor(id, dark))

/**
 * The 2026 design tokens (`docs/design-system.md`). Material 3's scheme has no slot for some of
 * them, so screens read them from `MaterialTheme.meterkat`.
 */
data class MeterkatColors(
    /** Every owned content background. */
    val ground: Color,
    /** Text, graph strokes, icons and the primary button fill. */
    val ink: Color,
    /** Metadata, axis labels and captions. */
    val inkSecondary: Color,
    /** Graph gridlines and baselines only. Never an outline around a box. */
    val inkFaint: Color,
    /** Selected provider, notice fills, the "now" point and the area under the actual line. */
    val amber: Color,
    /** Text and icons on amber. */
    val onAmber: Color,
    /** Fields, segmented tracks, pressed rows and other filled controls. */
    val surface: Color,
    /** The raised fill for sheets and dialogs. */
    val raised: Color,
    val focus: Color,
    val dangerTint: Color,
    val dark: Boolean,
    val danger: Color,
    val onDanger: Color,
) {
    /** Text and icons that used to be the coral accent. They are ink now; amber is never text. */
    val accentText: Color get() = ink
    /** Problems read as ink text plus an icon, never as colour alone. */
    val warn: Color get() = ink
    val ok: Color get() = ink
    /** The next-limit notice and other alerts: an amber fill (text on it is [onAmber]). */
    val urgentBg: Color get() = amber
    val divider: Color get() = inkFaint
    /** Chevrons and the sheet handle. */
    val faint: Color get() = inkSecondary
    val pill: Color get() = ground
    val navBar: Color get() = ground
    val grid: Color get() = inkFaint
    /** The dotted even-pace line. */
    val evenPace: Color get() = inkSecondary
}

private val LightExtras =
    MeterkatColors(
        ground = Color(0xFFFFFFFF),
        ink = Color(0xFF111111),
        inkSecondary = Color(0xFF555555),
        inkFaint = Color(0xFF111111).copy(alpha = .10f),
        amber = Amber,
        onAmber = OnAmber,
        surface = Color(0xFFF0F0F0),
        raised = Color.White,
        focus = Color(0xFF1F35C9),
        dangerTint = Color(0xFFFDE2E7),
        dark = false,
        danger = Color(0xFFC8102E),
        onDanger = Color.White,
    )

private val DarkExtras =
    MeterkatColors(
        ground = Color(0xFF111111),
        ink = Color(0xFFFFFFFF),
        inkSecondary = Color(0xFFBDBDBD),
        inkFaint = Color(0xFFFFFFFF).copy(alpha = .14f),
        amber = Amber,
        onAmber = OnAmber,
        surface = Color(0xFF242424),
        raised = Color(0xFF1E1E1E),
        focus = Color(0xFFC6E33A),
        dangerTint = Color(0xFF4A1521),
        dark = true,
        danger = Color(0xFFFF6B7D),
        onDanger = Color(0xFF111111),
    )

private val LocalMeterkatColors = staticCompositionLocalOf { LightExtras }

val MaterialTheme.meterkat: MeterkatColors
    @Composable @ReadOnlyComposable get() = LocalMeterkatColors.current

/** Meterkat's own black, white and amber, light or dark with the system. */
@Composable
fun MeterkatTheme(content: @Composable () -> Unit) {
    val dark = isSystemInDarkTheme()
    val scheme = meterkatColorScheme(dark)
    val extras = if (dark) DarkExtras else LightExtras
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
    CompositionLocalProvider(
        LocalMeterkatColors provides extras,
        LocalTextSelectionColors provides TextSelectionColors(
            handleColor = extras.ink,
            backgroundColor = extras.ink.copy(alpha = .25f),
        ),
    ) {
        MaterialTheme(
            colorScheme = scheme,
            typography = meterkatTypography(largeText),
            content = content,
        )
    }
}

/**
 * The brand palette as a Material 3 scheme: ink is the primary, the page and cards share the
 * ground, and amber is the selected/secondary container with [OnAmber] text.
 */
fun meterkatColorScheme(dark: Boolean): ColorScheme {
    val t = if (dark) DarkExtras else LightExtras
    return if (dark) {
        darkColorScheme(
            primary = t.ink,
            onPrimary = t.ground,
            primaryContainer = t.surface,
            onPrimaryContainer = t.ink,
            secondary = t.ink,
            onSecondary = t.ground,
            secondaryContainer = t.amber,
            onSecondaryContainer = t.onAmber,
            tertiary = t.ink,
            onTertiary = t.ground,
            tertiaryContainer = t.amber,
            onTertiaryContainer = t.onAmber,
            background = t.ground,
            onBackground = t.ink,
            surface = t.ground,
            onSurface = t.ink,
            surfaceVariant = t.surface,
            onSurfaceVariant = t.inkSecondary,
            surfaceTint = t.ground,
            surfaceContainerLowest = t.ground,
            surfaceContainerLow = t.surface,
            surfaceContainer = t.surface,
            surfaceContainerHigh = t.surface,
            surfaceContainerHighest = t.surface,
            inverseSurface = t.ink,
            inverseOnSurface = t.ground,
            inversePrimary = t.ground,
            scrim = Color.Black,
            surfaceBright = t.ground,
            surfaceDim = t.ground,
            outline = t.inkSecondary,
            outlineVariant = t.inkFaint.compositeOver(t.ground),
            error = t.danger,
            onError = t.onDanger,
            errorContainer = t.dangerTint,
            onErrorContainer = t.danger,
        )
    } else {
        lightColorScheme(
            primary = t.ink,
            onPrimary = t.ground,
            primaryContainer = t.surface,
            onPrimaryContainer = t.ink,
            secondary = t.ink,
            onSecondary = t.ground,
            secondaryContainer = t.amber,
            onSecondaryContainer = t.onAmber,
            tertiary = t.ink,
            onTertiary = t.ground,
            tertiaryContainer = t.amber,
            onTertiaryContainer = t.onAmber,
            background = t.ground,
            onBackground = t.ink,
            surface = t.ground,
            onSurface = t.ink,
            surfaceVariant = t.surface,
            onSurfaceVariant = t.inkSecondary,
            surfaceTint = t.ground,
            surfaceContainerLowest = t.ground,
            surfaceContainerLow = t.surface,
            surfaceContainer = t.surface,
            surfaceContainerHigh = t.surface,
            surfaceContainerHighest = t.surface,
            inverseSurface = t.ink,
            inverseOnSurface = t.ground,
            inversePrimary = t.ground,
            scrim = Color.Black,
            surfaceBright = t.ground,
            surfaceDim = t.ground,
            outline = t.inkSecondary,
            outlineVariant = t.inkFaint.compositeOver(t.ground),
            error = t.danger,
            onError = t.onDanger,
            errorContainer = t.dangerTint,
            onErrorContainer = t.danger,
        )
    }
}
