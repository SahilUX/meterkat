package com.sahil.meterkat.widget

import com.sahil.meterkat.domain.ProviderList
import com.sahil.meterkat.model.ProviderUsage
import com.sahil.meterkat.model.UsagePreferences
import com.sahil.meterkat.model.UsageWindow
import com.sahil.meterkat.model.providerNames
import java.io.File
import java.nio.ByteBuffer
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Lays the widgets out with the real Archivo files, like the app does. */
class WidgetLayoutsTest {
    private val now = Instant.parse("2026-12-22T12:00:00Z")
    private val fonts = Type.entries.associateWith {
        Advances(File("src/main/res/font/archivo_" + when (it) { Type.META, Type.BODY -> "regular"; Type.LABEL -> "medium"; else -> "display" } + ".ttf"))
    }

    /** A font file's advance widths, without kerning. */
    private class Advances(file: File) {
        private val data = ByteBuffer.wrap(file.readBytes())
        private fun u16(at: Int) = data.getShort(at).toInt() and 0xFFFF
        private val tables = (0 until u16(4)).associate { index ->
            val at = 12 + 16 * index
            String(ByteArray(4) { data.get(at + it) }) to data.getInt(at + 8)
        }
        private val units = u16(tables.getValue("head") + 18)
        private val metrics = u16(tables.getValue("hhea") + 34)
        private val cmap = tables.getValue("cmap").let { table ->
            (0 until u16(table + 2)).map { table + data.getInt(table + 8 + 8 * it) }.first { u16(it) == 4 }
        }

        private fun glyph(char: Char): Int {
            val segments = u16(cmap + 6) / 2
            val ends = cmap + 14
            val index = (0 until segments).first { u16(ends + 2 * it) >= char.code }
            val start = u16(ends + 2 * segments + 2 + 2 * index)
            if (start > char.code) return 0
            val delta = u16(ends + 4 * segments + 2 + 2 * index)
            val offsetAt = ends + 6 * segments + 2 + 2 * index
            val offset = u16(offsetAt)
            return if (offset == 0) (char.code + delta) and 0xFFFF else (u16(offsetAt + offset + 2 * (char.code - start)) + delta) and 0xFFFF
        }

        fun width(text: String, size: Float) =
            text.sumOf { u16(tables.getValue("hmtx") + 4 * minOf(glyph(it), metrics - 1)) } * size / units
    }

    private fun sheet(width: Float, height: Float, scale: Float = 1f) =
        Sheet(width, height, scale) { text, type, size -> fonts.getValue(type).width(text, size) }

    private fun window(id: String, label: String, percent: Int, hours: Int, kind: String = "model") =
        UsageWindow(id, kind, label, percent.toDouble(), now.plusSeconds(hours * 3600L).toString(), 604800)

    private fun provider(id: String, vararg windows: UsageWindow) =
        ProviderUsage(id, providerNames.getValue(id), plan = "plus", status = "ok", windows = windows.toList())

    private val claude = provider("claude", window("five_hour", "5-hour", 42, 2, "session"), window("weekly", "Weekly", 18, 76, "weekly"),
        window("weekly_fable", "Fable", 7, 76))
    private val chat = provider("openai", window("five_hour", "5-hour", 12, 1, "session"), window("weekly", "Weekly", 45, 120, "weekly"))
    private val many = providerNames.keys.map { id ->
        if (id == "claude") claude else if (id == "deepseek") provider(id) else provider(id, window("five_hour", "5-hour", 8, 4, "session"),
            window("weekly", "Weekly", 22, 98, "weekly"), window("monthly_flash", "Gemini 2.5 Flash-Lite", if (id == "antigravity") 100 else 9, 400),
            window("monthly", "Monthly", 35, 432, "monthly"))
    }

    /** [names] as accounts of ChatGPT beside Claude, the way the app shows them. */
    private fun accounts(vararg names: String?) =
        ProviderList.displayed(listOf(claude) + names.mapIndexed { index, name ->
            chat.copy(account = name, sourceClientId = "$index", windows = chat.windows.map { it.copy(percent = 10.0 + 20 * index) })
        }, UsagePreferences(), now)

    private fun data(providers: List<ProviderUsage>, old: Boolean = false) =
        WidgetData(providers, now, false, { WidgetReading(widgetRowName(it, 14), now.minusSeconds(720), old) }, "Updated 9:50 PM · sample")

    private fun Sheet.texts() = marks.filterIsInstance<Mark.Letters>().map { it.text }

    @Test fun theSmallWidgetIsTheIphones() {
        val sheet = sheet(126f, 126f).apply { providerLimits(data(listOf(claude)), claude) }
        assertEquals(listOf("Claude", "5-hour limit", "42%", "used", "Resets in 2h 0m", "18%", "3d 4h", "Week", "7%", "3d 4h", "Fable"), sheet.texts())
        // From the top: the name's line, the bottom of the last row.
        val letters = sheet.marks.filterIsInstance<Mark.Letters>()
        assertEquals(14 * 0.878f, letters.first().baseline, 0.01f)
        // iOS rounds the 15.23 pt line up to a third of a point.
        assertEquals(126 - 46 / 3f + 14 * 0.878f, letters.last().baseline, 0.01f)
        assertEquals(36f, letters[2].size, 0f)
    }

    @Test fun aLimitAlmostOutTakesARowAndTheRestAreCounted() {
        val five = claude.copy(windows = claude.windows + window("weekly_opus", "Opus", 31, 72) + window("monthly", "Monthly", 100, 288, "monthly"))
        val texts = sheet(126f, 126f).apply { providerLimits(data(listOf(five)), five) }.texts()
        assertTrue("$texts", texts.containsAll(listOf("Week", "Month", "100%", "+2")) && "Fable" !in texts)
    }

    @Test fun theOverviewListsFiveProvidersOrFourAndTheCacheLine() {
        fun texts(old: Boolean) = sheet(306f, 126f).apply { overview(data(many, old), widgetProviders(many)) }.texts()
        assertEquals(5, texts(false).count { it in providerNames.values } - 1)
        assertTrue("+8 more" in texts(false))
        assertTrue(texts(true).containsAll(listOf("+9 more", "Cached · 12 min ago")))
        // Antigravity is last and has a limit at 100%, so it leads.
        assertEquals("Antigravity", texts(false).first())
    }

    @Test fun aNarrowOverviewKeepsWholeNames() {
        val providers = listOf("claude", "openai", "opencode", "openrouter").map { provider(it, window("daily", "Daily", 30, 4, "daily")) }
        val texts = sheet(260f, 109f).apply { overview(data(providers), providers) }.texts()
        assertTrue("$texts", texts.containsAll(listOf("ChatGPT", "OpenCode", "OpenRouter")))
    }

    @Test fun allLimitsPicksTheIphonesPages() {
        fun texts(providers: List<ProviderUsage>, height: Float = 322f, tall: Boolean = false) =
            sheet(306f, height).apply { allLimits(data(providers), providers, tall) }.texts()
        assertTrue("Resets in 3d 4h" in texts(listOf(claude)))
        assertTrue("one line per provider, with resets: ${texts(many.take(4))}", texts(many.take(4)).let { "Wk" in it && "4d 2h" in it })
        assertTrue(texts(many.take(8)).let { "Wk" in it && "4d 2h" !in it })
        assertTrue("+6 more" in texts(many))
        assertTrue(texts(many, 534f, tall = true).none { it.endsWith("more") })
    }

    @Test fun accountsAreNamedWhereAProviderHasSeveral() {
        val shown = accounts("sam@example.com", "second.account@example.com", null)
        val second = shown[2]
        fun texts(width: Float, height: Float, draw: Sheet.() -> Unit) = sheet(width, height).apply(draw).texts()
        assertEquals(listOf("ChatGPT", "second.account", " · 5h", "30%"),
            texts(126f, 126f) { usageLimit(data(shown), second, second.windows[0]) }.take(4))
        assertTrue(texts(306f, 126f) { overview(data(shown), shown) }.containsAll(listOf("Claude", "sam", "Account 3")))
        val large = texts(306f, 322f) { allLimits(data(shown), shown, tall = false) }
        assertTrue("$large", large.containsAll(listOf("sam", "second", "Account 3")) || large.containsAll(listOf("sam@example.com", "Account 3")))
        assertTrue(texts(140f, 60f) { rectangular(data(shown), second, second.windows[0], emptyList()) }.any { "second.account" in it })
        assertTrue(sheet(126f, 126f).apply { usageLimit(data(shown), second, second.windows[0]) }.spoken.single().text
            .startsWith("ChatGPT, account 2, second.account@example.com, "))
        // One account: no name anywhere.
        assertTrue(texts(306f, 126f) { accounts("sam@example.com").let { overview(data(it), it) } }.none { "sam" in it })
    }

    @Test fun nothingIsDrawnOutsideAWidgetOrOverOtherText() {
        val single = listOf(claude, chat, accounts("averyveryverylongname@example.com", "b@example.com")[1], provider("deepseek"), many.last(), claude.copy(windows = many.last().windows + claude.windows))
        val lists = listOf(listOf(claude), listOf(claude, chat), many.take(4), many.take(8), many, accounts("sam@example.com", "second.account@example.com", null, "~/.codex_2"), listOf(provider("deepseek")))
        for (width in listOf(110, 125, 141, 160, 180, 200, 276, 292, 330, 360, 400)) for (height in listOf(50, 72, 102, 125, 141, 160, 180, 240, 300, 360, 480, 566, 640))
            for (scale in listOf(0.85f, 1f, 1.15f, 2f)) for (old in listOf(false, true)) {
                fun check(name: String, families: List<Family>, draw: Sheet.(Family) -> Unit) {
                    val (family, w, h) = widgetFamily(width.toFloat(), height.toFloat(), families)
                    assertTrue(w <= width - 16 && h <= height - 16)
                    val sheet = sheet(w, h, scale).apply { draw(family) }
                    val where = "$name $family ${width}x$height scale $scale old $old"
                    val boxes = sheet.marks.filterIsInstance<Mark.Letters>().map {
                        val wide = fonts.getValue(it.type).width(it.text, it.size)
                        assertTrue("$where: ${it.text} $it in $w x $h", it.x >= -0.1f && it.x + wide <= w + 0.6f &&
                            it.baseline - it.size * 0.72f >= -0.6f && it.baseline + it.size * 0.21f <= h + 0.6f)
                        it to floatArrayOf(it.x, it.baseline - it.size * 0.7f, it.x + wide, it.baseline)
                    }
                    for ((i, a) in boxes.withIndex()) for (b in boxes.drop(i + 1)) {
                        val apart = a.second[2] <= b.second[0] + 0.1f || b.second[2] <= a.second[0] + 0.1f ||
                            a.second[3] <= b.second[1] + 0.1f || b.second[3] <= a.second[1] + 0.1f
                        assertTrue("$where: ${a.first} over ${b.first}", apart)
                    }
                    assertTrue(where, sheet.spoken.isNotEmpty() && sheet.marks.isNotEmpty())
                    if (old && sheet.texts().any { it.endsWith("%") } && h >= 40)
                        assertTrue("$where shows its age: ${sheet.texts()}", sheet.texts().any { "ached" in it })
                    sheet.spoken.groupBy { it.column }.values.forEach { column ->
                        assertEquals(where, column.map { it.y }.sorted(), column.map { it.y })
                    }
                }
                for (provider in single) check(provider.id, listOf(Family.SMALL)) { family ->
                    val window = widgetHeadline(provider)
                    if (window == null) { if (family == Family.SMALL) unavailable(provider, null, "N/A", "No plan limits") else message("DeepSeek API: No plan limits") }
                    else if (family == Family.SMALL) providerLimits(data(single, old), provider)
                    else rectangular(data(single, old), provider, window, (widgetWindows(provider) - window).take(3).map { widgetTinyLabel(it) to it })
                }
                for (providers in lists) for (all in listOf(false, true)) {
                    val sorted = widgetProviders(providers)
                    val families = if (all) listOf(Family.EXTRA_LARGE, Family.LARGE, Family.MEDIUM, Family.SMALL) else listOf(Family.MEDIUM, Family.SMALL)
                    val lead = widgetLead(sorted, now)
                    check("${providers.size} providers", families) { family ->
                        when {
                            family == Family.LARGE || family == Family.EXTRA_LARGE -> allLimits(data(sorted, old), sorted, family == Family.EXTRA_LARGE)
                            family == Family.MEDIUM -> overview(data(sorted, old), sorted)
                            lead == null -> message("DeepSeek API: No plan limits")
                            family == Family.SMALL -> smallOverview(data(sorted, old), sorted)
                            else -> rectangular(data(sorted, old), lead.first, lead.second, emptyList())
                        }
                    }
                }
            }
    }
}
