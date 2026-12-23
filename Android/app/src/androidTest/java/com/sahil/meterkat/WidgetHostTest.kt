package com.sahil.meterkat

import android.appwidget.AppWidgetHost
import android.appwidget.AppWidgetHostView
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Rect
import android.os.Bundle
import android.os.SystemClock
import android.util.SizeF
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.sahil.meterkat.model.*
import com.sahil.meterkat.widget.*
import java.io.File
import java.net.URLEncoder
import java.time.Instant
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Hosts the real widgets at several sizes and saves a picture of each under the app's external
 * files (`widget-proofs/`). Needs `adb shell appwidget grantbind --package com.sahil.meterkat`.
 */
@RunWith(AndroidJUnit4::class)
class WidgetHostTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context get() = instrumentation.targetContext
    private val now = Instant.now()
    private val sessionPercent = AtomicReference(25.0)
    private val claudeWindows = AtomicReference<List<UsageWindow>?>(null)
    private val others = AtomicReference<List<ProviderUsage>>(emptyList())
    private val failures = mutableListOf<String>()

    private fun window(id: String, kind: String, label: String, percent: Double, seconds: Long) =
        UsageWindow(id, kind, label, percent, now.plusSeconds(seconds).toString(), 604800)

    private val snapshot get() = UsageSnapshot(now.toString(), providers = listOf(
        ProviderUsage("claude", "Claude", account = "alpha@example.test", status = "ok", fetchedAt = now.toString(),
            windows = claudeWindows.get() ?: listOf(
                window("weekly_fable", "model", "Fable", 13.0, 238000),
                window("weekly", "weekly", "Weekly", 40.0, 238000),
                window("five_hour", "session", "5-hour", sessionPercent.get(), 13100))),
        ProviderUsage("openai", "ChatGPT", account = "beta@example.test", status = "ok", fetchedAt = now.toString(),
            windows = listOf(
                window("weekly", "weekly", "Weekly", 50.0, 432000),
                window("five_hour", "session", "5-hour", 35.0, 10800)))) + others.get())

    private fun other(id: String, name: String, vararg windows: UsageWindow, status: String = "ok") =
        ProviderUsage(id, name, account = "$id@example.test", status = status, fetchedAt = now.toString(), windows = windows.toList())

    private val manyProviders = listOf(
        other("copilot", "GitHub Copilot", window("monthly", "monthly", "Monthly", 62.0, 700000)),
        other("opencode", "OpenCode Go", window("five_hour", "session", "5-hour", 8.0, 9000),
            window("weekly", "weekly", "Weekly", 21.0, 300000), window("monthly", "monthly", "Monthly", 44.0, 900000)),
        other("openrouter", "OpenRouter", window("key_limit", "credit", "Key limit", 12.0, 500000)),
        other("gemini", "Gemini CLI", window("daily_gemini-2.5-pro", "model", "Gemini 2.5 Pro", 71.0, 40000),
            window("daily_gemini-2.5-flash", "model", "Gemini 2.5 Flash", 5.0, 40000)),
        other("deepseek", "DeepSeek"),
        other("zai", "Z.ai", window("five_hour", "session", "5-hour", 30.0, 9000), window("weekly", "weekly", "Weekly", 100.0, 300000)),
        other("cursor", "Cursor", window("monthly", "monthly", "Monthly", 18.0, 900000)),
        other("kimi", "Kimi Code", window("five_hour", "session", "5-hour", 2.0, 9000), window("weekly", "weekly", "Weekly", 3.0, 300000)))

    @Test fun providerWidgetShowsEveryLimitThatFits() {
        val repository = (context.applicationContext as MeterkatApplication).repository
        val server = MockWebServer()
        val failing = AtomicBoolean(false)
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                if (failing.get()) return MockResponse().setResponseCode(503)
                val body = if (request.path == "/v1/usage") usageJson.encodeToString(snapshot)
                    else """{"generatedAt":"$now","series":[]}"""
                return MockResponse().setHeader("Content-Type", "application/json").setBody(body)
            }
        }
        server.start()
        val host = AppWidgetHost(context, 8127)
        val selections = context.getSharedPreferences("widget_selections", 0)
        val ids = mutableListOf<Int>()
        try {
            runBlocking {
                repository.initialize()
                repository.state.value.clients.toList().forEach { repository.remove(it.id) }
                repository.updatePreferences(UsagePreferences())
                val address = URLEncoder.encode(server.url("/").toString().trimEnd('/'), "UTF-8")
                repository.pair("meterkat://pair?local=$address&token=widget-test-token&name=Widget%20fixture")
            }
            instrumentation.runOnMainSync { host.startListening() }
            fun place(receiver: Class<*>): Pair<Int, AppWidgetHostView> {
                val manager = AppWidgetManager.getInstance(context)
                val id = host.allocateAppWidgetId()
                ids += id
                assertTrue("Run `adb shell appwidget grantbind --package ${context.packageName}` first",
                    manager.bindAppWidgetIdIfAllowed(id, ComponentName(context, receiver), sizeOptions(160, 180)))
                assertTrue(selections.edit().putString("$id.account", "claude|alpha@example.test")
                    .putString("$id.window", "weekly").commit())
                lateinit var view: AppWidgetHostView
                instrumentation.runOnMainSync {
                    view = host.createView(context, id, manager.getAppWidgetInfo(id))
                }
                return id to view
            }
            val (_, provider) = place(ProviderLimitsReceiver::class.java)
            val (_, single) = place(SingleLimitReceiver::class.java)
            val (_, all) = place(AllLimitsReceiver::class.java)

            val large = context.resources.configuration.fontScale > 1.1f
            val every = if (large) arrayOf("25%") else arrayOf("25%", "Week", "40%", "Fable", "13%")
            show(provider, 160, 180, "provider-small", *every)
            show(provider, 160, 130, "provider-short", *every)
            show(provider, 300, 220, "provider-large", *every)
            show(provider, 276, 102, "provider-one-row", *every)
            show(provider, 130, 130, "provider-narrow", *every)
            show(provider, 130, 102, "provider-narrow-short", *every)
            val smallest = show(provider, 110, 72, "provider-smallest", "25%")
            assertTrue("A limit that can't fit is counted: $smallest", smallest.any { "+1" in it } || hasDescription(provider, "more limit"))
            val more = listOf(
                window("five_hour", "session", "5-hour", 25.0, 13100),
                window("weekly", "weekly", "Weekly", 40.0, 238000),
                window("weekly_fable", "model", "Fable", 13.0, 238000),
                window("weekly_long", "model", "Opus Extended Thinking Preview", 100.0, 238000),
                window("monthly", "monthly", "Monthly", 31.0, 900000))
            for (count in listOf(1, 2, 5)) {
                claudeWindows.set(more.take(count))
                runBlocking { repository.refresh() }
                for ((width, height) in listOf(160 to 130, 160 to 180, 110 to 72, 300 to 220)) {
                    // With five limits the used-up one shows even where others are only counted.
                    val last = if (large || height == 72) "25%" else listOf("25%", "40%", "", "", "100%")[count - 1]
                    show(provider, width, height, "provider-$count-limits-${width}x$height", "25%", last)
                }
            }
            claudeWindows.set(null)
            runBlocking { repository.refresh() }
            show(single, 160, 160, "single-already-placed", "40%")
            val (_, overview) = place(UsageOverviewReceiver::class.java)
            for (count in listOf(0, 2, 4, 8)) {
                others.set(manyProviders.take(count))
                runBlocking { repository.refresh() }
                for ((width, height) in listOf(300 to 120, 330 to 160, 340 to 220, 200 to 160))
                    show(overview, width, height, "overview-${count + 2}-${width}x$height", "25%")
                for ((width, height) in listOf(320 to 480, 330 to 360, 320 to 240, 160 to 180, 180 to 360))
                    {
                    val name = "all-${count + 2}-${width}x$height"
                    val texts = show(all, width, height, name, "Claude")
                    if (!large && texts.any { "+${count + 2} more" in it }) failures += "$name lists no provider: $texts"
                }
            }
            others.set(manyProviders.take(2))
            runBlocking { repository.refresh() }

            failing.set(true)
            runBlocking {
                repository.refresh()
                repository.updatePreferences(repository.state.value.preferences.copy(remaining = true))
            }
            val stale = show(provider, 160, 180, "provider-small-stale", "75%", "left")
            assertTrue("A cached reading says so: $stale", stale.any { "Cached" in it } || hasDescription(provider, "Cached reading"))
            for ((width, height) in listOf(110 to 72, 130 to 102, 160 to 130, 276 to 102)) {
                val texts = show(provider, width, height, "provider-stale-${width}x$height", "75%")
                assertTrue("A cached reading at ${width}x$height is marked: $texts",
                    texts.any { "Cached" in it } || hasDescription(provider, "Cached reading"))
            }
            for ((view, name, size) in listOf(Triple(overview, "overview", 330 to 160), Triple(all, "all", 330 to 360),
                Triple(all, "all", 320 to 240), Triple(all, "all", 160 to 180))) {
                val texts = show(view, size.first, size.second, "$name-stale-${size.first}x${size.second}", "75%")
                assertTrue("$name marks cached readings: $texts", texts.any { "Cached" in it || " old" in it } || hasDescription(view, "Cached"))
            }
            sessionPercent.set(0.0)
            failing.set(false)
            runBlocking { repository.refresh() }
            for ((width, height) in listOf(110 to 72, 110 to 130, 130 to 102, 130 to 130, 276 to 102))
                show(provider, width, height, "provider-full-${width}x$height", "100%")
            assertTrue(failures.joinToString("\n"), failures.isEmpty())
        } finally {
            instrumentation.runOnMainSync { host.stopListening() }
            ids.forEach { host.deleteAppWidgetId(it) }
            host.deleteHost()
            selections.edit().apply { ids.forEach { remove("$it.account"); remove("$it.window") } }.commit()
            runBlocking {
                repository.state.value.clients.toList().forEach { repository.remove(it.id) }
                repository.updatePreferences(UsagePreferences())
            }
            server.shutdown()
        }
    }

    private fun hasDescription(node: View, text: String): Boolean =
        node.visibility == View.VISIBLE && node.contentDescription?.contains(text, ignoreCase = true) == true ||
            node is ViewGroup && (0 until node.childCount).any { hasDescription(node.getChildAt(it), text) }

    private fun sizeOptions(width: Int, height: Int) = Bundle().apply {
        putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, width)
        putInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, width)
        putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, height)
        putInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, height)
        putParcelableArrayList(AppWidgetManager.OPTION_APPWIDGET_SIZES,
            arrayListOf(SizeF(width.toFloat(), height.toFloat())))
    }

    /** Resizes the widget, waits until every [expected] text is drawn in full, and saves a picture. */
    private fun show(view: AppWidgetHostView, width: Int, height: Int, name: String, vararg expected: String): List<String> {
        instrumentation.runOnMainSync { view.updateAppWidgetOptions(sizeOptions(width, height)) }
        runBlocking { updateAllWidgets(context) }
        val density = context.resources.displayMetrics.density
        val w = (width * density).toInt()
        val h = (height * density).toInt()
        val deadline = SystemClock.elapsedRealtime() + 20_000
        var seen = emptyList<String>()
        while (SystemClock.elapsedRealtime() < deadline) {
            instrumentation.runOnMainSync {
                // A launcher reports the size inside the host view's padding, so draw at that size.
                // Android puts its default padding back when the app is reinstalled.
                view.setPadding(0, 0, 0, 0)
                view.measure(View.MeasureSpec.makeMeasureSpec(w, View.MeasureSpec.EXACTLY),
                    View.MeasureSpec.makeMeasureSpec(h, View.MeasureSpec.EXACTLY))
                view.layout(0, 0, w, h)
                seen = texts(view, view)
            }
            if (seen.containsAll(expected.toList())) {
                // The host applies a resize in two steps; let the last one land before the picture.
                SystemClock.sleep(500)
                instrumentation.runOnMainSync {
                    view.setPadding(0, 0, 0, 0)
                    view.measure(View.MeasureSpec.makeMeasureSpec(w, View.MeasureSpec.EXACTLY),
                        View.MeasureSpec.makeMeasureSpec(h, View.MeasureSpec.EXACTLY))
                    view.layout(0, 0, w, h)
                    seen = texts(view, view)
                    save(view, w, h, name)
                }
                val cut = cutTexts(view, view, wholeNames = !name.startsWith("provider"))
                if (cut.isNotEmpty()) failures += "$name at ${width}x$height cuts $cut"
                return seen
            }
            SystemClock.sleep(50)
        }
        instrumentation.runOnMainSync { save(view, w, h, "failed-$name") }
        fail("$name did not show ${expected.toList()} at ${width}x$height. Texts: $seen. Cut: ${cutTexts(view, view)}")
        return seen
    }

    private fun save(view: View, w: Int, h: Int, name: String) {
        val picture = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        view.draw(Canvas(picture))
        val folder = File(context.getExternalFilesDir(null), "widget-proofs").apply { mkdirs() }
        File(folder, "$name.png").outputStream().use { picture.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    /** The texts that are drawn whole: not cut by [root] or by any container on the way up to it. */
    private fun texts(node: View, root: AppWidgetHostView): List<String> = when (node) {
        is TextView -> if (cutBy(node, root) == null) listOf(node.text.toString()) else emptyList()
        is ViewGroup -> (0 until node.childCount).flatMap { texts(node.getChildAt(it), root) }
        else -> emptyList()
    }

    /** Percentages, short provider names and how old a reading is. */
    private fun mustBeWhole(text: String, names: Boolean) = text.endsWith("%") && text.length <= 4 || " old" in text || "ago" in text ||
        names && text in setOf("Claude", "ChatGPT", "OpenCode", "OpenRouter", "Copilot", "Gemini", "Cursor", "Z.ai", "DeepSeek API")

    private fun cutTexts(node: View, root: AppWidgetHostView, wholeNames: Boolean = true): List<String> = when (node) {
        is TextView -> listOfNotNull(cutBy(node, root)?.let { "\"${node.text}\" by $it px" },
            "\"${node.text}\" with an ellipsis".takeIf {
                mustBeWhole(node.text.toString(), wholeNames) && (node.layout?.getEllipsisCount(0) ?: 0) > 0 })
        is ViewGroup -> (0 until node.childCount).flatMap { cutTexts(node.getChildAt(it), root, wholeNames) }
        else -> emptyList()
    }

    /** How many pixels of [text]'s glyphs are outside a container's padding box, or null. */
    private fun cutBy(text: TextView, root: AppWidgetHostView): Int? {
        val glyphs = text.layout ?: return 0
        // The font's own padding below the last line may be cut; the letters may not.
        val metrics = text.paint.fontMetricsInt
        val bottom = text.paddingTop + glyphs.getLineBaseline(glyphs.lineCount - 1) + metrics.descent
        var worst = bottom - text.height
        var parent = text.parent
        while (parent is ViewGroup) {
            val spot = Rect(0, 0, text.width, bottom)
            parent.offsetDescendantRectToMyCoords(text, spot)
            worst = maxOf(worst, spot.bottom - (parent.height - parent.paddingBottom),
                spot.right - (parent.width - parent.paddingRight))
            if (parent === root) break
            parent = parent.parent
        }
        return worst.takeIf { it > 1 || text.width == 0 }
    }
}
