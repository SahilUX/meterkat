package com.sahil.meterkat

import android.app.LocaleManager
import android.appwidget.AppWidgetHost
import android.appwidget.AppWidgetHostView
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Rect
import android.graphics.drawable.BitmapDrawable
import android.os.Build
import android.os.Bundle
import android.os.LocaleList
import android.os.SystemClock
import android.util.SizeF
import android.view.View
import android.view.ViewGroup
import android.widget.ImageView
import androidx.core.view.isVisible
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.sahil.meterkat.model.*
import com.sahil.meterkat.widget.*
import java.io.File
import java.net.URLEncoder
import java.time.Instant
import java.time.LocalTime
import java.time.ZoneId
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
    private val served = AtomicReference<UsageSnapshot>()

    private fun window(id: String, kind: String, label: String, percent: Int, hours: Double?, days: Int = 0) =
        UsageWindow(id, kind, label, percent.toDouble(),
            // Half a minute more, so that the countdowns stay as they are while the test runs.
            hours?.let { now.plusSeconds(days * 86400L + (it * 3600).toLong() + 40).toString() }, 604800)

    private fun provider(id: String, name: String, plan: String, vararg windows: UsageWindow) =
        ProviderUsage(id, name, plan = plan, account = "$id@example.test", status = "ok", fetchedAt = now.toString(), windows = windows.toList())

    /** `WidgetSampleData` in Shared/WidgetLayouts.swift, which the iPhone's pictures are drawn from. */
    private val sample = listOf(
        provider("claude", "Claude", "max", window("five_hour", "session", "5-hour", 42, 2 + 1 / 6.0),
            window("weekly", "weekly", "Weekly", 18, 4.0, 3), window("weekly_fable", "model", "Fable", 7, 4.0, 3)),
        provider("openai", "ChatGPT", "plus", window("five_hour", "session", "5-hour", 12, 1 + 25 / 60.0),
            window("weekly", "weekly", "Weekly", 45, 0.0, 5)),
        provider("opencode", "OpenCode Go", "go", window("five_hour", "session", "5-hour", 8, 4.0),
            window("weekly", "weekly", "Weekly", 22, 2.0, 4), window("monthly", "monthly", "Monthly", 35, 0.0, 18)),
        provider("openrouter", "OpenRouter", "free", window("daily", "daily", "Free requests", 30, 9.0),
            window("key_limit", "credit", "Key credit limit", 64, null)),
        provider("copilot", "Copilot", "pro", window("monthly", "monthly", "Premium requests", 27, 0.0, 12)),
        provider("gemini", "Gemini", "free", window("daily", "daily", "Daily", 15, 7.0),
            window("daily_gemini-2.5-pro", "model", "Gemini 2.5 Pro", 52, 7.0),
            window("daily_gemini-2.5-flash", "model", "Gemini 2.5 Flash", 9, 7.0),
            window("daily_gemini-2.5-flash-lite", "model", "Gemini 2.5 Flash-Lite", 3, 7.0)),
        provider("cursor", "Cursor", "pro", window("monthly", "monthly", "Included requests", 61, 0.0, 20)),
        provider("zai", "Z.ai", "lite", window("five_hour", "session", "5-hour", 33, 3.0), window("monthly", "monthly", "Monthly", 11, 0.0, 25)))

    /** Five limits, the last one used up. */
    private val full = sample.map { provider ->
        if (provider.id != "claude") provider else provider.copy(windows = provider.windows +
            window("weekly_opus", "model", "Opus", 31, 0.0, 3) + window("monthly", "monthly", "Monthly", 100, 0.0, 12))
    }

    /** Updated at 9:50 PM, like the iPhone's pictures. */
    private val clock = now.atZone(ZoneId.systemDefault()).with(LocalTime.of(21, 50)).toInstant()

    private fun snapshot(providers: List<ProviderUsage>, old: Boolean = false) = UsageSnapshot(clock.toString(), host = "sample",
        providers = if (old) providers.map { it.copy(fetchedAt = now.minusSeconds(12 * 60 + 10).toString(), stale = true) } else providers)

    @Test fun widgetsAreTheIphonesAtEverySize() {
        val repository = (context.applicationContext as MeterkatApplication).repository
        val server = MockWebServer()
        served.set(snapshot(sample))
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val body = if (request.path == "/v1/usage") usageJson.encodeToString(served.get())
                    else """{"generatedAt":"$now","series":[]}"""
                return MockResponse().setHeader("Content-Type", "application/json").setBody(body)
            }
        }
        server.start()
        val host = AppWidgetHost(context, 8127)
        val selections = context.getSharedPreferences("widget_selections", 0)
        val ids = mutableListOf<Int>()
        fun serve(providers: List<ProviderUsage>, old: Boolean = false) {
            served.set(snapshot(providers, old))
            runBlocking { repository.refresh() }
        }
        try {
            runBlocking {
                repository.initialize()
                repository.state.value.clients.toList().forEach { repository.remove(it.id) }
                repository.updatePreferences(UsagePreferences())
            }
            instrumentation.runOnMainSync { host.startListening() }
            fun place(receiver: Class<*>): AppWidgetHostView {
                val manager = AppWidgetManager.getInstance(context)
                val id = host.allocateAppWidgetId()
                ids += id
                assertTrue("Run `adb shell appwidget grantbind --package ${context.packageName}` first",
                    manager.bindAppWidgetIdIfAllowed(id, ComponentName(context, receiver), sizeOptions(160, 180)))
                assertTrue(selections.edit().putString("$id.account", "claude|claude@example.test")
                    .putString("$id.window", "weekly").commit())
                lateinit var view: AppWidgetHostView
                instrumentation.runOnMainSync { view = host.createView(context, id, manager.getAppWidgetInfo(id)) }
                return view
            }
            val provider = place(ProviderLimitsReceiver::class.java)
            val single = place(SingleLimitReceiver::class.java)
            val overview = place(UsageOverviewReceiver::class.java)
            val all = place(AllLimitsReceiver::class.java)

            show(provider, 158, 158, "small-not-paired", "Open Meterkat to pair with your computer", layers = 1)
            runBlocking {
                val address = URLEncoder.encode(server.url("/").toString().trimEnd('/'), "UTF-8")
                repository.pair("meterkat://pair?local=$address&token=widget-test-token&name=Widget%20fixture")
            }
            // The iPhone's own sizes, for pictures side by side.
            show(provider, 158, 158, "small-normal", "Claude, 5-hour limit, 42 percent used, resets in 2 hours 10 minutes", "Fable weekly, 7 percent used")
            show(single, 158, 158, "small-single", "Claude, weekly limit, 18 percent used")
            show(overview, 338, 158, "medium-many", "Cursor, monthly limit, 61 percent used", "Copilot, monthly limit, 27 percent used", "2 more")
            show(all, 338, 354, "large-many", "Cursor, monthly limit, 61 percent used", "Z.ai, 5-hour limit, 33 percent used", "Updated ")
            show(all, 338, 566, "extra-large", "resets in 25 days")
            // Sizes launchers give, larger and smaller than an iPhone's.
            for ((width, height) in listOf(110 to 72, 130 to 102, 141 to 141, 180 to 200, 276 to 102, 300 to 220))
                show(provider, width, height, "provider-${width}x$height", "Claude, 5-hour limit, 42 percent used")
            for ((width, height) in listOf(180 to 100, 200 to 160, 276 to 125, 380 to 200))
                show(overview, width, height, "overview-${width}x$height", "Cursor, monthly limit, 61 percent used")
            for ((width, height) in listOf(160 to 180, 320 to 240, 320 to 480, 380 to 420))
                show(all, width, height, "all-${width}x$height", "Cursor, monthly limit, 61 percent used")
            readsLeftToRight(overview)
            serve(sample.take(2))
            show(overview, 338, 158, "medium-normal", "Claude, 5-hour limit, 42 percent used", "ChatGPT, 5-hour limit, 12 percent used")
            serve(sample.take(3))
            show(all, 338, 354, "large-normal", "OpenCode Go, Go", "monthly limit, 35 percent used")
            serve(full)
            show(provider, 158, 158, "small-many", "monthly limit, 100 percent used, resets in 12 days", "2 more")
            show(provider, 110, 72, "provider-full-110x72", "100 percent used")
            show(overview, 338, 158, "medium-full", "Claude, monthly limit, 100 percent used")
            serve(sample, old = true)
            show(provider, 158, 158, "small-old", "Claude, 5-hour limit, 42 percent used", "Cached · 12 min ago")
            show(provider, 110, 72, "provider-old-110x72", "Cached · 12 min ago")
            show(overview, 338, 158, "medium-old", "Cached · 12 min ago", "3 more")
            show(all, 338, 354, "large-old", "Cached · 12 min ago")
            serve(sample)
            runBlocking { repository.updatePreferences(repository.state.value.preferences.copy(remaining = true)) }
            show(overview, 338, 158, "medium-left", "Cursor, monthly limit, 39 percent remaining")
            runBlocking { repository.updatePreferences(repository.state.value.preferences.copy(
                providers = mapOf("claude" to ProviderPreferences(enabled = false)))) }
            show(provider, 158, 158, "small-off", "Claude, Turned off in Meterkat")
            show(single, 158, 158, "small-single-off", "Claude, Weekly limit, Turned off in Meterkat")
            // A message replaces the usage drawn before it. It has one colour, so one picture.
            runBlocking { repository.updatePreferences(UsagePreferences()) }
            show(single, 158, 158, "small-single-again", "Claude, weekly limit, 18 percent used", layers = 3)
            serve(sample.drop(1))
            show(single, 158, 158, "small-single-gone", "Choose an account in widget settings.", layers = 1)
            serve(sample)
            show(single, 158, 158, "small-single-back", "Claude, weekly limit, 18 percent used", layers = 3)
            runBlocking { repository.state.value.clients.toList().forEach { repository.remove(it.id) } }
            show(single, 158, 158, "small-single-unpaired", "Open Meterkat to pair with your computer", layers = 1)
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

    /** The picture never mirrors, so in a right-to-left language the leading provider is still read on the left. */
    private fun readsLeftToRight(overview: AppWidgetHostView) {
        if (Build.VERSION.SDK_INT < 33) return
        val locales = context.getSystemService(LocaleManager::class.java)
        fun use(tags: String, direction: Int) {
            locales.applicationLocales = LocaleList.forLanguageTags(tags)
            val deadline = SystemClock.elapsedRealtime() + 10_000
            while (context.resources.configuration.layoutDirection != direction && SystemClock.elapsedRealtime() < deadline) SystemClock.sleep(50)
            assertEquals(direction, context.resources.configuration.layoutDirection)
            instrumentation.runOnMainSync { overview.layoutDirection = direction }
        }
        try {
            use("ar", View.LAYOUT_DIRECTION_RTL)
            show(overview, 338, 158, "medium-rtl", "Cursor, monthly limit, 61 percent used")
            instrumentation.runOnMainSync {
                val lead = checkNotNull(find(overview, "Cursor, monthly limit"))
                assertEquals(0, Rect().also { lead.getDrawingRect(it); overview.offsetDescendantRectToMyCoords(lead, it) }.left)
            }
        } finally {
            use("", View.LAYOUT_DIRECTION_LTR)
        }
    }

    private fun find(node: View, text: String): View? = if (node.contentDescription?.startsWith(text) == true) node
        else (node as? ViewGroup)?.let { group -> (0 until group.childCount).firstNotNullOfOrNull { find(group.getChildAt(it), text) } }

    /** What TalkBack reads, in order. */
    private fun spoken(node: View): List<String> = listOfNotNull(node.contentDescription?.toString()?.takeIf { it.isNotEmpty() }) +
        if (node is ViewGroup) (0 until node.childCount).flatMap { spoken(node.getChildAt(it)) } else emptyList()

    private fun pictures(node: View): Int = when (node) {
        is ImageView -> if ((node.drawable as? BitmapDrawable)?.bitmap != null && node.isVisible && node.width > 0) 1 else 0
        is ViewGroup -> (0 until node.childCount).sumOf { pictures(node.getChildAt(it)) }
        else -> 0
    }

    private fun sizeOptions(width: Int, height: Int) = Bundle().apply {
        putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, width)
        putInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, width)
        putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, height)
        putInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, height)
        putParcelableArrayList(AppWidgetManager.OPTION_APPWIDGET_SIZES,
            arrayListOf(SizeF(width.toFloat(), height.toFloat())))
    }

    /** Resizes the widget, waits until it says every one of [expected], and saves a picture. */
    private fun show(view: AppWidgetHostView, width: Int, height: Int, name: String, vararg expected: String, layers: Int? = null) {
        instrumentation.runOnMainSync { view.updateAppWidgetOptions(sizeOptions(width, height)) }
        runBlocking { updateAllWidgets(context) }
        val density = context.resources.displayMetrics.density
        val w = Math.round(width * density)
        val h = Math.round(height * density)
        fun layout() {
            // A launcher reports the size inside the host view's padding, so draw at that size.
            // Android puts its default padding back when the app is reinstalled.
            view.setPadding(0, 0, 0, 0)
            view.measure(View.MeasureSpec.makeMeasureSpec(w, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(h, View.MeasureSpec.EXACTLY))
            view.layout(0, 0, w, h)
        }
        val deadline = SystemClock.elapsedRealtime() + 15_000
        var seen = emptyList<String>()
        while (SystemClock.elapsedRealtime() < deadline) {
            instrumentation.runOnMainSync { layout(); seen = spoken(view) }
            if (expected.all { text -> seen.any { text in it } }) {
                // The host applies a resize in two steps; let the last one land before the picture.
                SystemClock.sleep(400)
                instrumentation.runOnMainSync {
                    layout()
                    save(view, w, h, name)
                    if (layers == null) assertTrue("$name has pictures", pictures(view) >= 2)
                    else assertEquals("$name's pictures", layers, pictures(view))
                }
                return
            }
            SystemClock.sleep(50)
        }
        instrumentation.runOnMainSync { save(view, w, h, "failed-$name") }
        fail("$name did not say ${expected.toList()} at ${width}x$height. It said: $seen")
    }

    private fun save(view: View, w: Int, h: Int, name: String) {
        val picture = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        view.draw(Canvas(picture))
        val folder = File(context.getExternalFilesDir(null), "widget-proofs").apply { mkdirs() }
        File(folder, "$name.png").outputStream().use { picture.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }
}
