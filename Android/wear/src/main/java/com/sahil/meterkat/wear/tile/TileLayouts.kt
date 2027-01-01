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
    private const val Coral = 0xFFFFFFFF.toInt()
    private const val Ink = 0xFFFFFFFF.toInt()
    private const val Sub = 0xFFA3A3A3.toInt()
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
            .setModifiers(Modifiers.Builder().setClickable(openApp(packageName, activityClass))
                .setBackground(Background.Builder().setColor(argb(0xFF111111.toInt())).build()).build())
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
        val row = model.rows.first()
        val reset = row.resetAt?.let { resetText(it, now) }
            ?: text("Reset time unavailable", 14f, Sub)
        return Column.Builder()
            .setWidth(dp((screenWidthDp * .76f).coerceIn(120f, 210f)))
            .setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_CENTER)
            .addContent(text("${row.providerName} · ${row.limitTitle}", 14f, Ink))
            .apply { row.account?.let { addContent(text(it, 14f, Sub)) } }
            .addContent(spacer(8f))
            .addContent(text("${row.percent}%", 36f, Ink, bold = true))
            .addContent(text("used", 14f, Sub))
            .addContent(spacer(8f))
            .addContent(reset)
            .addContent(text("${if (model.stale) "Cached" else "Updated"} · ${model.updatedAgo}", 12f, Sub))
            .build()
    }

    private fun resetText(resetAt: Instant, now: Instant): LayoutElement {
        val seconds = Duration.between(now, resetAt).seconds
        val fallback = "Resets in ${WatchUsageLogic.countdown(seconds)}"
        val minutes = DynamicBuilders.DynamicInstant.platformTimeWithSecondsPrecision()
            .durationUntil(DynamicBuilders.DynamicInstant.withSecondsPrecision(resetAt)).toIntMinutes()
        fun num(value: DynamicBuilders.DynamicInt32) = value.format()
        fun lit(value: String) = DynamicBuilders.DynamicString.constant(value)
        val dynamic = when {
            seconds / 60 >= 1_440 -> lit("Resets in ").concat(num(minutes.div(1_440))).concat(lit("d ")).concat(num(minutes.rem(1_440).div(60))).concat(lit("h"))
            seconds / 60 >= 60 -> lit("Resets in ").concat(num(minutes.div(60))).concat(lit("h ")).concat(num(minutes.rem(60))).concat(lit("m"))
            else -> lit("Resets in ").concat(num(minutes)).concat(lit("m"))
        }
        return Text.Builder().setText(StringProp.Builder(fallback).setDynamicValue(dynamic).build())
            .setMaxLines(1).setMultilineAlignment(LayoutElementBuilders.TEXT_ALIGN_CENTER)
            .setLayoutConstraintsForDynamicText(StringLayoutConstraint.Builder("Resets in 00d 00h").build())
            .setFontStyle(font(14f, Sub)).build()
    }

    private fun spacer(size: Float): LayoutElement = Spacer.Builder().setHeight(dp(size)).build()
    private fun font(size: Float, color: Int, bold: Boolean = false) = FontStyle.Builder()
        .setSize(sp(size)).setColor(argb(color))
        .setWeight(if (bold) LayoutElementBuilders.FONT_WEIGHT_BOLD else LayoutElementBuilders.FONT_WEIGHT_NORMAL).build()
    private fun text(value: String, size: Float, color: Int, bold: Boolean = false): LayoutElement =
        Text.Builder().setText(value).setMaxLines(2)
            .setMultilineAlignment(LayoutElementBuilders.TEXT_ALIGN_CENTER)
            .setFontStyle(font(size, color, bold)).build()
}
