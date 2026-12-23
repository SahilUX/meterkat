package com.sahil.meterkat.widget

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.Shader
import android.widget.RemoteViews
import androidx.core.content.res.ResourcesCompat
import com.sahil.meterkat.R
import com.sahil.meterkat.brand.providerLogoArgb
import com.sahil.meterkat.ui.providerLogoResource
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * Turns a [Sheet] into pictures. A launcher refuses an app's own fonts in widget text (`RemoteViews`
 * inflates in a restricted context), so Archivo can only reach the Home Screen drawn. The letters are
 * alpha masks that the launcher tints with its own light or dark colour; logos have a picture for each.
 */
internal class WidgetPainter(private val context: Context) {
    private val metrics = context.resources.displayMetrics
    private val regular = ResourcesCompat.getFont(context, R.font.archivo_regular)
    private val medium = ResourcesCompat.getFont(context, R.font.archivo_medium)
    private val display = ResourcesCompat.getFont(context, R.font.archivo_display)
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG or Paint.LINEAR_TEXT_FLAG)

    private fun style(type: Type, size: Float) = paint.apply {
        typeface = when (type) {
            Type.META, Type.BODY -> regular
            Type.LABEL -> medium
            Type.NUMBER, Type.LEAD_NUMBER -> display
        }
        fontFeatureSettings = if (type == Type.LABEL || type == Type.BODY) null else "tnum"
        textSize = size
    }

    /** Width in dp of [text] at [size] dp. */
    fun advance(text: String, type: Type, size: Float) = style(type, size * 8).measureText(text) / 8

    /** The pictures of [sheet], with its content [left] and [top] dp from the widget's corner. */
    fun remoteViews(sheet: Sheet, left: Float, top: Float): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.widget_canvas)
        // A widget update may carry one and a half screens of pictures. It can hold a layout for each of
        // four sizes, so each gets a quarter.
        val budget = metrics.widthPixels.toLong() * metrics.heightPixels * 6 / 4
        var density = metrics.density
        var layers = layers(sheet, density)
        val bytes = layers.sumOf { it.bitmap?.allocationByteCount?.toLong() ?: 0 }
        if (bytes > budget) {
            density *= sqrt(budget.toDouble() / bytes).toFloat()
            layers = layers(sheet, density)
        }
        for (layer in layers) {
            // An empty layer is set too: launchers draw an update into the views that are already there.
            views.setImageViewBitmap(layer.view, layer.bitmap)
            views.setViewPadding(layer.view, ((left + layer.x) * metrics.density).roundToInt(), ((top + layer.y) * metrics.density).roundToInt(), 0, 0)
        }
        return views
    }

    /** A picture for the image [view], [x] and [y] dp from the content's corner. */
    private class Layer(val view: Int, val x: Float, val y: Float, val bitmap: Bitmap?)

    private fun layers(sheet: Sheet, density: Float): List<Layer> {
        val letters = sheet.marks.filterIsInstance<Mark.Letters>()
        val logos = sheet.marks.filterIsInstance<Mark.Logo>()
        return listOf(
            layer(R.id.widget_ink, letters.filter { it.tone == Tone.INK } + sheet.marks.filterIsInstance<Mark.Link>(), density, Bitmap.Config.ALPHA_8, false),
            layer(R.id.widget_secondary, letters.filter { it.tone == Tone.SECONDARY }, density, Bitmap.Config.ALPHA_8, false),
            layer(R.id.widget_logos_day, logos, density, Bitmap.Config.ARGB_8888, false),
            layer(R.id.widget_logos_night, logos, density, Bitmap.Config.ARGB_8888, true),
            // Apart from the logos, which would make both of their pictures as wide as the widget.
            layer(R.id.widget_dot, sheet.marks.filterIsInstance<Mark.Dot>(), density, Bitmap.Config.ARGB_8888, false),
        )
    }

    private fun layer(view: Int, marks: List<Mark>, density: Float, config: Bitmap.Config, night: Boolean): Layer {
        if (marks.isEmpty()) return Layer(view, 0f, 0f, null)
        val boxes = marks.map { mark ->
            when (mark) {
                is Mark.Letters -> floatArrayOf(mark.x - 2, mark.baseline - mark.size, mark.x + advance(mark.text, mark.type, mark.size) + 2, mark.baseline + mark.size * 0.3f)
                is Mark.Logo -> floatArrayOf(mark.x, mark.y, mark.x + mark.size, mark.y + mark.size)
                is Mark.Dot -> floatArrayOf(mark.x, mark.y, mark.x + 7, mark.y + 7)
                is Mark.Link -> floatArrayOf(mark.x, mark.y, mark.x + mark.size, mark.y + mark.size)
            }
        }
        // Whole pixels, so that nothing is blurred by a fraction when the launcher places the picture.
        val x = floor(boxes.minOf { it[0] } * density) / density
        val y = floor(boxes.minOf { it[1] } * density) / density
        val width = ceil((boxes.maxOf { it[2] } - x) * density).toInt().coerceAtLeast(1)
        val height = ceil((boxes.maxOf { it[3] } - y) * density).toInt().coerceAtLeast(1)
        val bitmap = Bitmap.createBitmap(width, height, config)
        bitmap.density = (density * android.util.DisplayMetrics.DENSITY_DEFAULT).toInt()
        val canvas = Canvas(bitmap)
        canvas.scale(density, density)
        canvas.translate(-x, -y)
        for (mark in marks) when (mark) {
            is Mark.Letters -> canvas.drawText(mark.text, mark.x, mark.baseline, style(mark.type, mark.size).apply { color = Color.BLACK; shader = null })
            is Mark.Logo -> logo(canvas, mark, night)
            is Mark.Dot -> canvas.drawCircle(mark.x + 3.5f, mark.y + 3.5f, 3.5f, paint.apply { color = AMBER; shader = null })
            is Mark.Link -> drawable(canvas, R.drawable.ic_widget_link, Color.BLACK, mark.x, mark.y, mark.size)
        }
        return Layer(view, x, y, bitmap)
    }

    private fun logo(canvas: Canvas, mark: Mark.Logo, night: Boolean) {
        val resource = providerLogoResource(mark.provider) ?: return
        val color = providerLogoArgb(mark.provider, night).toInt()
        if (mark.provider != "gemini") return drawable(canvas, resource, color, mark.x, mark.y, mark.size)
        // The two ends of `UsageFormat.providerLogoStyle` in Shared.
        val layer = canvas.saveLayer(mark.x, mark.y, mark.x + mark.size, mark.y + mark.size, null)
        drawable(canvas, resource, color, mark.x, mark.y, mark.size)
        canvas.drawRect(mark.x, mark.y, mark.x + mark.size, mark.y + mark.size, Paint().apply {
            shader = LinearGradient(mark.x + mark.size, mark.y + mark.size, mark.x, mark.y, color, 0xFFEA4335.toInt(), Shader.TileMode.CLAMP)
            xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC_IN)
        })
        canvas.restoreToCount(layer)
    }

    private fun drawable(canvas: Canvas, resource: Int, color: Int, x: Float, y: Float, size: Float) {
        val drawable = ResourcesCompat.getDrawable(context.resources, resource, null)?.mutate() ?: return
        drawable.setTint(color)
        canvas.save()
        canvas.translate(x, y)
        // Vector bounds are whole numbers.
        canvas.scale(size / 1000, size / 1000)
        drawable.setBounds(0, 0, 1000, 1000)
        drawable.draw(canvas)
        canvas.restore()
    }

    private companion object {
        const val AMBER = 0xFFFFB000.toInt()
    }
}
