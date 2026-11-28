package com.sahil.meterkat.wear.tile

import androidx.wear.protolayout.ActionBuilders
import androidx.wear.protolayout.ColorBuilders.argb
import androidx.wear.protolayout.DimensionBuilders.dp
import androidx.wear.protolayout.DimensionBuilders.expand
import androidx.wear.protolayout.DimensionBuilders.sp
import androidx.wear.protolayout.LayoutElementBuilders
import androidx.wear.protolayout.LayoutElementBuilders.Box
import androidx.wear.protolayout.LayoutElementBuilders.Column
import androidx.wear.protolayout.LayoutElementBuilders.FontStyle
import androidx.wear.protolayout.LayoutElementBuilders.LayoutElement
import androidx.wear.protolayout.LayoutElementBuilders.Row
import androidx.wear.protolayout.LayoutElementBuilders.Spacer
import androidx.wear.protolayout.LayoutElementBuilders.Text
import androidx.wear.protolayout.ModifiersBuilders
import androidx.wear.protolayout.ModifiersBuilders.Background
import androidx.wear.protolayout.ModifiersBuilders.Corner
import androidx.wear.protolayout.ModifiersBuilders.Modifiers
import androidx.wear.protolayout.TypeBuilders.StringLayoutConstraint
import androidx.wear.protolayout.TypeBuilders.StringProp
import androidx.wear.protolayout.expression.DynamicBuilders
import com.sahil.meterkat.wear.WatchUsageLogic
import com.sahil.meterkat.wear.WatchUsageLogic.TileModel
import com.sahil.meterkat.wear.WatchUsageLogic.TileRow
import java.time.Duration
import java.time.Instant

/** The tile's layout, kept free of Context so a preview can build it. Colours follow the app's dark palette. */
object TileLayouts {
    private const val Coral = 0xFFE8906F.toInt()
    private const val Ink = 0xFFF2F2F7.toInt()
    private const val Sub = 0xFFA1A1A8.toInt()
    private const val Warn = 0xFFFF9F0A.toInt()
    private const val BarHeight = 6f

    /** Opens the Meterkat app when the tile is tapped. */
    private fun openApp(packageName: String, activityClass: String): ModifiersBuilders.Clickable =
        ModifiersBuilders.Clickable.Builder()
            .setId("open")
            .setOnClick(
                ActionBuilders.LaunchAction.Builder()
                    .setAndroidActivity(
                        ActionBuilders.AndroidActivity.Builder()
                            .setPackageName(packageName).setClassName(activityClass).build(),
                    ).build(),
            ).build()

    fun layout(model: TileModel?, now: Instant, screenWidthDp: Float, packageName: String, activityClass: String): LayoutElement {
        val body: LayoutElement = if (model == null) empty() else rows(model, now, screenWidthDp)
        return Box.Builder()
            .setWidth(expand()).setHeight(expand())
            .setModifiers(Modifiers.Builder().setClickable(openApp(packageName, activityClass)).build())
            .addContent(body)
            .build()
    }

    private fun empty(): LayoutElement =
        Column.Builder()
            .setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_CENTER)
            .addContent(text("Meterkat", 16f, Coral, bold = true))
            .addContent(spacer(4f))
            .addContent(
                Text.Builder().setText("Open Meterkat on your phone to sync usage.")
                    .setMaxLines(3).setMultilineAlignment(LayoutElementBuilders.TEXT_ALIGN_CENTER)
                    .setFontStyle(font(12f, Sub)).build(),
            )
            .setModifiers(Modifiers.Builder().setPadding(ModifiersBuilders.Padding.Builder().setAll(dp(28f)).build()).build())
            .build()

    private fun rows(model: TileModel, now: Instant, screenWidthDp: Float): LayoutElement {
        val barWidth = (screenWidthDp * 0.62f).coerceIn(90f, 170f)
        val column = Column.Builder().setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_START)
        model.rows.forEachIndexed { index, row ->
            if (index > 0) column.addContent(spacer(7f))
            column.addContent(limit(row, now, barWidth))
        }
        if (model.stale) {
            column.addContent(spacer(5f))
            column.addContent(text("Updated ${model.updatedAgo}", 10f, Warn))
        }
        return column.build()
    }

    private fun limit(row: TileRow, now: Instant, barWidth: Float): LayoutElement {
        val tint = row.tint
        val header = Row.Builder().setWidth(dp(barWidth)).setVerticalAlignment(LayoutElementBuilders.VERTICAL_ALIGN_CENTER)
            .addContent(
                Box.Builder().setWidth(dp(7f)).setHeight(dp(7f))
                    .setModifiers(Modifiers.Builder().setBackground(background(tint, 3.5f)).build()).build(),
            )
            .addContent(spacer(4f, horizontal = true))
            .addContent(
                Text.Builder().setText("${row.providerName} ${row.limitTitle}").setMaxLines(1)
                    .setOverflow(LayoutElementBuilders.TEXT_OVERFLOW_ELLIPSIZE_END)
                    .setFontStyle(font(12f, Ink, bold = true)).build(),
            )
            .addContent(Spacer.Builder().setWidth(expand()).build())
            .addContent(text("${row.percent}%", 14f, Ink, bold = true))
            .build()
        val fill = (barWidth * maxOf(row.percent, 2) / 100f).coerceAtMost(barWidth)
        val bar = Box.Builder().setWidth(dp(barWidth)).setHeight(dp(BarHeight))
            .setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_START)
            .setModifiers(Modifiers.Builder().setBackground(background((tint and 0x00FFFFFF) or (0x38 shl 24), BarHeight / 2)).build())
            .addContent(
                Box.Builder().setWidth(dp(fill)).setHeight(dp(BarHeight))
                    .setModifiers(Modifiers.Builder().setBackground(background(tint, BarHeight / 2)).build()).build(),
            ).build()
        val column = Column.Builder().setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_START)
            .addContent(header).addContent(spacer(3f)).addContent(bar)
        row.resetAt?.let { column.addContent(spacer(2f)).addContent(resetText(it, now)) }
        return column.build()
    }

    /** "resets 2h 14m", counting down on its own where the watch supports dynamic text. */
    private fun resetText(resetAt: Instant, now: Instant): LayoutElement {
        val seconds = Duration.between(now, resetAt).seconds
        val fallback = "resets ${WatchUsageLogic.countdown(seconds)}"
        val minutes = DynamicBuilders.DynamicInstant.platformTimeWithSecondsPrecision()
            .durationUntil(DynamicBuilders.DynamicInstant.withSecondsPrecision(resetAt))
            .toIntMinutes()
        fun num(value: DynamicBuilders.DynamicInt32) = value.format()
        fun lit(s: String) = DynamicBuilders.DynamicString.constant(s)
        val m = seconds / 60
        val dynamic = when {
            m >= 1_440 -> lit("resets ").concat(num(minutes.div(1_440))).concat(lit("d ")).concat(num(minutes.rem(1_440).div(60))).concat(lit("h"))
            m >= 60 -> lit("resets ").concat(num(minutes.div(60))).concat(lit("h ")).concat(num(minutes.rem(60))).concat(lit("m"))
            else -> lit("resets ").concat(num(minutes)).concat(lit("m"))
        }
        return Text.Builder()
            .setText(StringProp.Builder(fallback).setDynamicValue(dynamic).build())
            .setMaxLines(1)
            .setMultilineAlignment(LayoutElementBuilders.TEXT_ALIGN_START)
            .setLayoutConstraintsForDynamicText(StringLayoutConstraint.Builder("resets 00d 00h").build())
            .setFontStyle(font(10f, Sub)).build()
    }

    private fun background(color: Int, radius: Float): Background =
        Background.Builder().setColor(argb(color)).setCorner(Corner.Builder().setRadius(dp(radius)).build()).build()

    private fun font(size: Float, color: Int, bold: Boolean = false): FontStyle =
        FontStyle.Builder().setSize(sp(size)).setColor(argb(color))
            .apply { if (bold) setWeight(LayoutElementBuilders.FONT_WEIGHT_BOLD) }.build()

    private fun text(value: String, size: Float, color: Int, bold: Boolean = false): Text =
        Text.Builder().setText(value).setMaxLines(1).setFontStyle(font(size, color, bold)).build()

    private fun spacer(size: Float, horizontal: Boolean = false): Spacer =
        Spacer.Builder().apply { if (horizontal) setWidth(dp(size)) else setHeight(dp(size)) }.build()
}
