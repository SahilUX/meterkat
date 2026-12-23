package com.sahil.meterkat.widget

import kotlin.math.ceil

/** The type table's widget column (`BrandRole` in Shared/Brand.swift): size in dp, and how far it grows with the text size. */
internal enum class Type(val size: Float, val maxScale: Float) {
    /** Archivo Regular with tabular figures. */
    META(12f, 15 / 13f),
    LABEL(14f, 19 / 17f),
    BODY(14f, 19 / 17f),
    /** Archivo ExtraCondensed Black. */
    NUMBER(36f, 36 / 34f),
    LEAD_NUMBER(44f, 36 / 34f),
}

/** Colours are the launcher's to choose, so that light and dark switch without a redraw. */
internal enum class Tone { INK, SECONDARY }

/** Archivo's line, from its `hhea` table: 0.878 above the baseline and 0.210 below. */
internal const val ASCENT = 0.878f
internal const val LINE = 1.088f

internal sealed interface Mark {
    data class Letters(val text: String, val type: Type, val size: Float, val tone: Tone, val x: Float, val baseline: Float) : Mark
    data class Logo(val provider: String, val x: Float, val y: Float, val size: Float) : Mark
    data class Dot(val x: Float, val y: Float) : Mark
    data class Link(val x: Float, val y: Float, val size: Float) : Mark
}

/** What TalkBack reads for the part of a widget [column] that starts at [y] dp. */
internal data class Spoken(val column: Int, val y: Float, val text: String)

/**
 * A widget's drawing inside its padding, in dp. [fontScale] is the system's text size: like the iPhone's
 * widgets it stops at iOS's xLarge, because a widget can't grow with its text. [advance] measures a text
 * at a size in dp.
 */
internal class Sheet(val width: Float, val height: Float, private val fontScale: Float,
    private val advance: (String, Type, Float) -> Float) {
    val marks = mutableListOf<Mark>()
    val spoken = mutableListOf<Spoken>()
    /** Where a second column starts, or null. */
    var split: Float? = null

    fun size(type: Type) = type.size * minOf(fontScale, type.maxScale)

    /** iOS rounds a line up to a whole pixel, a third of a point. */
    fun line(type: Type) = ceil(size(type) * LINE * 3) / 3

    fun width(text: String, type: Type, scale: Float = 1f) = advance(text, type, size(type) * scale)

    /** Draws [text] with its line's top at [top], and says where it ends. */
    fun text(text: String, type: Type, tone: Tone, x: Float, top: Float, scale: Float = 1f): Float {
        marks += Mark.Letters(text, type, size(type) * scale, tone, x, top + size(type) * ASCENT)
        return x + width(text, type, scale)
    }

    /** [text] that ends at [end]. */
    fun textEnd(text: String, type: Type, tone: Tone, end: Float, top: Float) {
        text(text, type, tone, end - width(text, type), top)
    }

    /** [text] in [room] dp: smaller down to [least], then cut with "…". */
    fun fitted(text: String, type: Type, tone: Tone, x: Float, top: Float, room: Float, least: Float = 1f): Float {
        val full = width(text, type)
        if (full <= room) return text(text, type, tone, x, top)
        val scale = (room / full).coerceIn(least, 1f)
        if (width(text, type, scale) <= room + 0.1f) return text(text, type, tone, x, top, scale)
        val kept = (text.length - 1 downTo 0).firstOrNull { width(text.take(it).trimEnd() + "…", type, scale) <= room } ?: return x
        return text(text.take(kept).trimEnd() + "…", type, tone, x, top, scale)
    }

    fun say(y: Float, text: String, column: Int = 0) {
        spoken += Spoken(column, y, text)
    }
}
