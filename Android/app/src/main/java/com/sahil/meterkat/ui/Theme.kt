package com.sahil.meterkat.ui

import android.app.Activity
import android.content.ContextWrapper
import android.os.Build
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.core.view.WindowCompat

/** One accent. Amber is a fill (selected provider, notices, the "now" point), never text. */
val Amber = Color(0xFFFFB000)

/** Text and icons on amber. White on amber is forbidden. */
val OnAmber = Color(0xFF111111)

/**
 * Legacy provider tints. The 2026 design never colours text or graph lines with these; only the
 * home-screen widgets (a later phase) still read them.
 */
fun providerColor(id: String): Color =
    when (id) {
        "claude" -> Color(0xFFD97757)
        "openai" -> Color(0xFF10A37F)
        "opencode" -> Color(0xFF5B82F5)
        "openrouter" -> Color(0xFF9466F2)
        "copilot" -> Color(0xFF8957E5)
        "gemini" -> Color(0xFF1C69FF)
        "cursor" -> Color(0xFF8C8C94)
        "zai" -> Color(0xFF14B8A6)
        "kimi" -> Color(0xFFF25959)
        "minimax" -> Color(0xFF4D85FA)
        "bailian" -> Color(0xFFF07833)
        "deepseek" -> Color(0xFF336ED1)
        "tokenharbor" -> Color(0xFFEC4899)
        "antigravity" -> Color(0xFFEAB308)
        else -> Color(0xFFD97757)
    }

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
    /** Sheets and drawers only. Never behind graphs or rows. */
    val surface: Color,
    val dark: Boolean,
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
        inkSecondary = Color(0xFF5C5C5C),
        inkFaint = Color(0xFF111111).copy(alpha = .10f),
        amber = Amber,
        onAmber = OnAmber,
        surface = Color(0xFFF2F2F2),
        dark = false,
    )

private val DarkExtras =
    MeterkatColors(
        ground = Color(0xFF111111),
        ink = Color(0xFFFFFFFF),
        inkSecondary = Color(0xFFA3A3A3),
        inkFaint = Color(0xFFFFFFFF).copy(alpha = .14f),
        amber = Amber,
        onAmber = OnAmber,
        surface = Color(0xFF1E1E1E),
        dark = true,
    )

private val LocalMeterkatColors = staticCompositionLocalOf { LightExtras }

val MaterialTheme.meterkat: MeterkatColors
    @Composable @ReadOnlyComposable get() = LocalMeterkatColors.current

/**
 * @param dynamic "Use system colours": take the neutral colours from the wallpaper-based scheme
 *   (Android 12+). Amber stays amber. Off by default.
 */
@Composable
fun MeterkatTheme(dynamic: Boolean = false, content: @Composable () -> Unit) {
    val dark = isSystemInDarkTheme()
    val context = LocalContext.current
    val useDynamic = dynamic && Build.VERSION.SDK_INT >= 31
    val scheme =
        if (useDynamic) {
            if (dark) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
        } else meterkatColorScheme(dark)
    val brand = if (dark) DarkExtras else LightExtras
    val extras =
        if (useDynamic)
            brand.copy(
                ground = scheme.background,
                ink = scheme.onBackground,
                inkSecondary = scheme.onSurfaceVariant,
                inkFaint = scheme.onBackground.copy(alpha = if (dark) .14f else .10f),
                surface = scheme.surfaceContainerHigh,
            )
        else brand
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
            surfaceContainer = t.ground,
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
            error = t.ink,
            onError = t.ground,
            errorContainer = t.amber,
            onErrorContainer = t.onAmber,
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
            surfaceContainer = t.ground,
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
            error = t.ink,
            onError = t.ground,
            errorContainer = t.amber,
            onErrorContainer = t.onAmber,
        )
    }
}
