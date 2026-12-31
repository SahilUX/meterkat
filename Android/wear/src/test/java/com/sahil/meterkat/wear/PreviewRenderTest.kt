package com.sahil.meterkat.wear

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Typeface
import android.view.View
import android.widget.FrameLayout
import androidx.core.content.ContextCompat
import androidx.test.core.app.ApplicationProvider
import androidx.wear.protolayout.LayoutElementBuilders
import androidx.wear.protolayout.ResourceBuilders
import androidx.wear.tiles.renderer.TileRenderer
import androidx.wear.watchface.complications.data.ComplicationData
import androidx.wear.watchface.complications.data.ComplicationText
import androidx.wear.watchface.complications.data.ComplicationType
import androidx.wear.watchface.complications.data.LongTextComplicationData
import androidx.wear.watchface.complications.data.RangedValueComplicationData
import androidx.wear.watchface.complications.data.ShortTextComplicationData
import androidx.wear.watchface.complications.datasource.ComplicationRequest
import com.sahil.meterkat.wear.complication.UsageComplicationService
import com.sahil.meterkat.wear.tile.TileLayouts
import java.io.File
import java.time.Duration
import java.time.Instant
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * Renders the real complication data and the real tile layout on the JVM. These are not watch
 * renders: the complication slots are drawn by [drawSlot], not by a watch face, and the tile goes
 * through the ProtoLayout renderer inside Robolectric. Set -PmeterkatRenders=<dir> to save PNGs.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w227dp-h227dp-xhdpi")
class PreviewRenderTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val outDir: File? = System.getProperty("meterkat.renders")?.let { File(it).apply { mkdirs() } }

    private fun payload(): String = """[
      {"id":"claude","name":"Claude","status":"ok","windows":[
        {"id":"five_hour","label":"5h","percent":32.0,"resetsAt":"${Instant.now().plus(Duration.ofHours(2).plusMinutes(14))}","windowSeconds":18000},
        {"id":"weekly","label":"Weekly","percent":18.0,"resetsAt":"${Instant.now().plus(Duration.ofDays(3).plusHours(4))}","windowSeconds":604800}]},
      {"id":"openai","name":"Codex","status":"ok","windows":[
        {"id":"five_hour","label":"5h","percent":71.0,"resetsAt":"${Instant.now().plus(Duration.ofMinutes(48))}","windowSeconds":18000},
        {"id":"weekly","label":"Weekly","percent":9.0,"resetsAt":"${Instant.now().plus(Duration.ofDays(5))}","windowSeconds":604800}]}
    ]"""

    private fun seed(age: Duration) {
        UsageStore.save(context, payload(), Instant.now().minus(age).toString())
    }

    private fun clear() {
        context.getSharedPreferences("meterkat_usage", Context.MODE_PRIVATE).edit().clear().commit()
    }

    private fun save(name: String, bitmap: Bitmap) {
        outDir?.let { dir -> File(dir, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) } }
    }

    // ---- complications ----

    private fun request(type: ComplicationType): ComplicationData {
        val service = Robolectric.setupService(UsageComplicationService::class.java)
        return runBlocking { service.onComplicationRequest(ComplicationRequest(1, type, false)) }
            ?: error("no data for $type")
    }

    private val types = listOf(ComplicationType.RANGED_VALUE, ComplicationType.SHORT_TEXT, ComplicationType.LONG_TEXT)

    @Test fun complicationsFresh() {
        seed(Duration.ofMinutes(1))
        val data = types.map { request(it) }
        val ranged = data[0] as RangedValueComplicationData
        assertEquals("71%", text(ranged.text))
        assertEquals("5h", text(ranged.title))
        assertEquals(71f, ranged.value, 0.5f)
        assertNotNull(ranged.monochromaticImage)
        val short = data[1] as ShortTextComplicationData
        assertEquals("71%", text(short.text))
        assertEquals("5h", text(short.title))
        assertNotNull(short.monochromaticImage)
        val long = data[2] as LongTextComplicationData
        assertTrue(text(long.text).startsWith("Codex 5h 71% · resets "))
        save("complications-fresh", sheet(data))
    }

    @Test fun complicationsStale() {
        seed(Duration.ofHours(6))
        val data = types.map { request(it) }
        val staleRanged = data[0] as RangedValueComplicationData
        assertEquals("old", text(staleRanged.title))
        assertNull(staleRanged.monochromaticImage)
        val short = data[1] as ShortTextComplicationData
        assertEquals("old", text(short.title))
        assertNull(short.monochromaticImage)
        assertTrue(text((data[2] as LongTextComplicationData).text).endsWith("6h ago"))
        save("complications-stale", sheet(data))
    }

    private fun seedAccounts() = UsageStore.save(context, """[
      {"id":"claude","name":"Claude","status":"ok","account":"sam@example.com","windows":[{"id":"five_hour","label":"5-hour","percent":32.0,"windowSeconds":18000}]},
      {"id":"claude","name":"Claude","status":"ok","account":"second.account@example.com","windows":[
        {"id":"five_hour","label":"5-hour","percent":88.0,"resetsAt":"${Instant.now().plus(Duration.ofMinutes(85))}","windowSeconds":18000}]}
    ]""", Instant.now().toString())

    @Test fun complicationsNameTheAccount() {
        seedAccounts()
        val data = types.map { request(it) }
        assertEquals("5h #2", text((data[0] as RangedValueComplicationData).title))
        assertEquals("5h #2", text((data[1] as ShortTextComplicationData).title))
        val long = data[2] as LongTextComplicationData
        assertEquals("second.account", text(long.title))
        assertTrue(text(long.text).startsWith("Claude 5h #2 88% · resets "))
        assertTrue(text(long.contentDescription).startsWith("Claude, account 2, second.account@example.com, 5h usage"))
        save("complications-accounts", sheet(data))
    }

    @Test fun tileNamesTheAccount() {
        seedAccounts()
        val model = WatchUsageLogic.tile(UsageStore.load(context), Instant.now())
        assertEquals("second.account", model?.rows?.first()?.account)
        assumeRendering()
        save("tile-accounts", renderTile(model))
    }

    @Test fun complicationsWithNoPhoneData() {
        clear()
        val data = types.map { request(it) }
        assertEquals("--", text((data[0] as RangedValueComplicationData).text))
        assertEquals("Open Meterkat on phone", text((data[2] as LongTextComplicationData).text))
        save("complications-no-data", sheet(data))
    }

    @Test fun previewDataExistsForEverySupportedType() {
        val service = Robolectric.setupService(UsageComplicationService::class.java)
        types.forEach { assertNotNull(service.getPreviewData(it)) }
        assertNull(service.getPreviewData(ComplicationType.MONOCHROMATIC_IMAGE))
    }

    private fun text(t: ComplicationText?): String = t?.getTextAt(context.resources, Instant.now())?.toString().orEmpty()

    /** The three complications side by side, each in a slot like a watch face would give it. */
    private fun sheet(data: List<ComplicationData>): Bitmap {
        val bitmap = Bitmap.createBitmap(1000, 330, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        canvas.drawColor(Color.BLACK)
        drawSlot(canvas, data[0], RectF(30f, 40f, 280f, 290f))
        drawSlot(canvas, data[1], RectF(320f, 40f, 570f, 290f))
        drawSlot(canvas, data[2], RectF(610f, 85f, 970f, 245f))
        return bitmap
    }

    private fun drawSlot(canvas: Canvas, data: ComplicationData, box: RectF) {
        val coral = 0xFFD97757.toInt()
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        fun label(value: String, x: Float, y: Float, size: Float, color: Int = Color.WHITE, bold: Boolean = false) {
            paint.style = Paint.Style.FILL; paint.color = color; paint.textSize = size; paint.textAlign = Paint.Align.CENTER
            paint.typeface = if (bold) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
            canvas.drawText(value, x, y, paint)
        }
        fun icon(complication: ComplicationData, cx: Float, cy: Float, size: Float) {
            val image = when (complication) {
                is ShortTextComplicationData -> complication.monochromaticImage
                is LongTextComplicationData -> complication.monochromaticImage
                else -> null
            } ?: return
            val drawable = image.image.loadDrawable(context) ?: return
            drawable.setTint(Color.WHITE)
            drawable.setBounds((cx - size / 2).toInt(), (cy - size / 2).toInt(), (cx + size / 2).toInt(), (cy + size / 2).toInt())
            drawable.draw(canvas)
        }
        paint.color = 0xFF1C1C1E.toInt()
        when (data) {
            is RangedValueComplicationData -> {
                val cx = box.centerX(); val cy = box.centerY()
                canvas.drawCircle(cx, cy, box.width() / 2, paint)
                val ring = RectF(box).apply { inset(16f, 16f) }
                paint.style = Paint.Style.STROKE; paint.strokeWidth = 16f; paint.strokeCap = Paint.Cap.ROUND
                paint.color = (coral and 0xFFFFFF) or (0x38 shl 24)
                canvas.drawArc(ring, 135f, 270f, false, paint)
                paint.color = coral
                canvas.drawArc(ring, 135f, 270f * (data.value - data.min) / (data.max - data.min), false, paint)
                label(text(data.text), cx, cy + 14f, 62f, bold = true)
                data.title?.let { label(text(it), cx, cy + 60f, 34f, color = 0xFFA1A1A8.toInt()) }
            }
            is ShortTextComplicationData -> {
                canvas.drawCircle(box.centerX(), box.centerY(), box.width() / 2, paint)
                icon(data, box.centerX(), box.centerY() - 52f, 62f)
                data.title?.let { label(text(it), box.centerX(), box.centerY() - 36f, 36f, color = 0xFFA1A1A8.toInt()) }
                label(text(data.text), box.centerX(), box.centerY() + 52f, 68f, bold = true)
            }
            is LongTextComplicationData -> {
                canvas.drawRoundRect(box, 80f, 80f, paint)
                icon(data, box.left + 62f, box.centerY(), 64f)
                // A watch face wraps long text onto two lines.
                val lines = text(data.text).split(" · ", limit = 2)
                val cx = box.left + 100f + (box.right - 24f - (box.left + 100f)) / 2
                label(lines[0], cx, box.centerY() - (if (lines.size > 1) 6f else -10f), 32f, bold = true)
                lines.getOrNull(1)?.let { label(it, cx, box.centerY() + 36f, 28f, color = 0xFFA1A1A8.toInt()) }
            }
            else -> error("unexpected $data")
        }
    }

    // ---- tile ----

    private fun renderTile(model: WatchUsageLogic.TileModel?): Bitmap {
        val layout = TileLayouts.layout(model, Instant.now(), 227f, context.packageName, MainActivity::class.java.name)
        val parent = FrameLayout(context)
        val renderer = TileRenderer(context, { it.run() }, { })
        val future = renderer.inflateAsync(
            LayoutElementBuilders.Layout.fromLayoutElement(layout),
            ResourceBuilders.Resources.Builder().setVersion("1").build(),
            parent,
        )
        shadowOf(android.os.Looper.getMainLooper()).idle()
        assertTrue("tile inflated", future.isDone)
        val size = 454
        parent.measure(View.MeasureSpec.makeMeasureSpec(size, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(size, View.MeasureSpec.EXACTLY))
        parent.layout(0, 0, size, size)
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        canvas.drawColor(Color.BLACK)
        canvas.save()
        canvas.clipPath(Path().apply { addCircle(size / 2f, size / 2f, size / 2f, Path.Direction.CW) })
        parent.draw(canvas)
        canvas.restore()
        return bitmap
    }

    private fun litPixels(bitmap: Bitmap): Int {
        var lit = 0
        for (y in 0 until bitmap.height step 2) for (x in 0 until bitmap.width step 2)
            if (bitmap.getPixel(x, y) != Color.BLACK) lit++
        return lit
    }

    /** The renderer needs transitive R classes (-Pandroid.nonTransitiveRClass=false); run it on demand only. */
    private fun assumeRendering() = assumeTrue("set -PmeterkatRenders=<dir> -Pandroid.nonTransitiveRClass=false", outDir != null)

    @Test fun tileLayoutBuildsForEveryState() {
        listOf(Duration.ofMinutes(1), Duration.ofHours(6)).forEach { age ->
            seed(age)
            val layout = TileLayouts.layout(WatchUsageLogic.tile(UsageStore.load(context), Instant.now()), Instant.now(), 227f, context.packageName, MainActivity::class.java.name)
            assertTrue(LayoutElementBuilders.Layout.fromLayoutElement(layout).toByteArray().isNotEmpty())
        }
        clear()
        val empty = TileLayouts.layout(null, Instant.now(), 227f, context.packageName, MainActivity::class.java.name)
        assertTrue(LayoutElementBuilders.Layout.fromLayoutElement(empty).toByteArray().isNotEmpty())
    }

    @Test fun tileFresh() {
        assumeRendering()
        seed(Duration.ofMinutes(1))
        val bitmap = renderTile(WatchUsageLogic.tile(UsageStore.load(context), Instant.now()))
        assertTrue("tile draws content", litPixels(bitmap) > 500)
        save("tile-fresh", bitmap)
    }

    @Test fun tileStale() {
        assumeRendering()
        seed(Duration.ofHours(6))
        val bitmap = renderTile(WatchUsageLogic.tile(UsageStore.load(context), Instant.now()))
        assertTrue(litPixels(bitmap) > 500)
        save("tile-stale", bitmap)
    }

    @Test fun tileWithNoPhoneData() {
        assumeRendering()
        clear()
        val bitmap = renderTile(WatchUsageLogic.tile(UsageStore.load(context), Instant.now()))
        assertTrue(litPixels(bitmap) > 200)
        save("tile-no-data", bitmap)
    }
}
