package com.sahil.meterkat.ui

import androidx.compose.material3.Typography
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import com.sahil.meterkat.R

/** Archivo ExtraCondensed Black, for the big numbers and screen titles. */
val ArchivoDisplay = FontFamily(Font(R.font.archivo_display, FontWeight.Black))

/** Archivo Regular, Medium and SemiBold. Bold maps to SemiBold: there is no heavier static cut. */
val Archivo =
    FontFamily(
        Font(R.font.archivo_regular, FontWeight.Normal),
        Font(R.font.archivo_medium, FontWeight.Medium),
        Font(R.font.archivo_semibold, FontWeight.SemiBold),
        Font(R.font.archivo_semibold, FontWeight.Bold),
    )

/** At this font scale and above the condensed title falls back to Archivo SemiBold. */
const val LARGE_TEXT_SCALE = 1.3f

private const val TNUM = "tnum"

/**
 * The type roles of `docs/design-system.md`, phone sizes in sp. All carry tabular figures so
 * percentages and times don't jiggle as they change.
 */
object MeterkatType {
    /** A window percentage on a graph list. */
    val number = TextStyle(fontFamily = ArchivoDisplay, fontWeight = FontWeight.Black, fontSize = 40.sp, lineHeight = 44.sp, fontFeatureSettings = TNUM)
    /** The percentage in a detail sheet. */
    val numberDetail = number.copy(fontSize = 64.sp, lineHeight = 68.sp)
    /** A screen heading. */
    val title = TextStyle(fontFamily = ArchivoDisplay, fontWeight = FontWeight.Black, fontSize = 34.sp, lineHeight = 38.sp, fontFeatureSettings = TNUM)
    val section = TextStyle(fontFamily = Archivo, fontWeight = FontWeight.SemiBold, fontSize = 20.sp, lineHeight = 26.sp, fontFeatureSettings = TNUM)
    val body = TextStyle(fontFamily = Archivo, fontWeight = FontWeight.Normal, fontSize = 17.sp, lineHeight = 24.sp, fontFeatureSettings = TNUM)
    /** Buttons and row titles. */
    val label = TextStyle(fontFamily = Archivo, fontWeight = FontWeight.Medium, fontSize = 17.sp, lineHeight = 24.sp, fontFeatureSettings = TNUM)
    val meta = TextStyle(fontFamily = Archivo, fontWeight = FontWeight.Normal, fontSize = 14.sp, lineHeight = 20.sp, fontFeatureSettings = TNUM)
}

/**
 * The Material 3 type scale on the brand roles. [largeText] swaps the condensed display face for
 * SemiBold, so long words fit at accessibility sizes.
 */
fun meterkatTypography(largeText: Boolean = false): Typography {
    fun TextStyle.display() =
        if (largeText) copy(fontFamily = Archivo, fontWeight = FontWeight.SemiBold) else this
    val m = MeterkatType
    return Typography(
        displayLarge = m.numberDetail.display(),
        displayMedium = m.number.display(),
        displaySmall = m.title.display().copy(fontSize = 28.sp, lineHeight = 32.sp),
        headlineLarge = m.title.display(),
        headlineMedium = m.title.display().copy(fontSize = 28.sp, lineHeight = 32.sp),
        headlineSmall = m.title.display().copy(fontSize = 24.sp, lineHeight = 28.sp),
        titleLarge = m.section,
        titleMedium = m.section.copy(fontSize = 17.sp, lineHeight = 24.sp),
        titleSmall = m.label.copy(fontSize = 14.sp, lineHeight = 20.sp),
        bodyLarge = m.body,
        bodyMedium = m.body,
        bodySmall = m.meta,
        labelLarge = m.label,
        labelMedium = m.meta.copy(fontWeight = FontWeight.Medium),
        labelSmall = m.meta,
    )
}
