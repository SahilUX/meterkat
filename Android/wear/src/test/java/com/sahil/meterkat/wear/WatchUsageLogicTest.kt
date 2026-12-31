package com.sahil.meterkat.wear

import java.time.Duration
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WatchUsageLogicTest {
    private val now = Instant.parse("2026-11-28T12:00:00Z")

    private fun window(id: String, percent: Double, resetIn: Duration? = Duration.ofHours(2).plusMinutes(14), label: String = id) =
        WatchWindow(id, label, percent, resetIn?.let { now.plus(it).toString() }, windowSeconds = 18_000)

    private fun provider(id: String, name: String, vararg windows: WatchWindow, stale: Boolean = false, status: String = "ok") =
        WatchProvider(id, name, status = status, windows = windows.toList(), stale = stale)

    private fun snapshot(vararg providers: WatchProvider, generatedAt: Instant? = now.minusSeconds(60)) =
        UsageSnapshot(providers.toList(), generatedAt, receivedAt = now.minusSeconds(30))

    private val demo = snapshot(
        provider("claude", "Claude", window("five_hour", 32.0), window("weekly", 18.0, Duration.ofDays(3).plusHours(4))),
        provider("openai", "Codex", window("five_hour", 71.0), window("weekly", 9.0)),
    )

    // ---- selection ----

    @Test fun mostUsedIsTheHighestPercentAcrossProviders() {
        val limit = WatchUsageLogic.mostUsed(demo, now)!!
        assertEquals("openai", limit.provider.id)
        assertEquals("five_hour", limit.window.id)
    }

    @Test fun tiesGoToTheSessionThenTheFirstProvider() {
        val tied = snapshot(
            provider("claude", "Claude", window("weekly", 50.0), window("five_hour", 50.0)),
            provider("openai", "Codex", window("five_hour", 50.0)),
        )
        val order = WatchUsageLogic.byUse(tied, now)
        assertEquals(listOf("claude" to "five_hour", "openai" to "five_hour", "claude" to "weekly"),
            order.map { it.provider.id to it.window.id })
    }

    @Test fun aLimitPastItsResetCountsAsZero() {
        val past = snapshot(provider("claude", "Claude", window("five_hour", 95.0, Duration.ofMinutes(-5)), window("weekly", 20.0)))
        val limit = WatchUsageLogic.mostUsed(past, now)!!
        assertEquals("weekly", limit.window.id)
        assertEquals(0.0, past.providers[0].windows[0].effectivePercent(now), 0.0)
    }

    @Test fun noLimitsMeansNoComplication() {
        assertNull(WatchUsageLogic.complicationFor(snapshot(provider("claude", "Claude")), now))
        assertNull(WatchUsageLogic.complicationFor(null, now))
        assertNull(WatchUsageLogic.tile(null, now))
        assertNull(WatchUsageLogic.tile(snapshot(provider("claude", "Claude")), now))
    }

    // ---- staleness ----

    @Test fun freshDataIsNotStale() {
        assertFalse(WatchUsageLogic.isStale(demo, now))
    }

    @Test fun dataOlderThanThreeHoursIsStale() {
        val old = snapshot(provider("claude", "Claude", window("five_hour", 10.0)), generatedAt = now.minus(Duration.ofHours(3)).minusSeconds(1))
        assertTrue(WatchUsageLogic.isStale(old, now))
        val edge = old.copy(generatedAt = now.minus(Duration.ofHours(3)))
        assertFalse(WatchUsageLogic.isStale(edge, now))
    }

    @Test fun withoutACompanionTimeTheWatchReceiveTimeDecides() {
        val s = UsageSnapshot(demo.providers, generatedAt = null, receivedAt = now.minus(Duration.ofHours(5)))
        assertTrue(WatchUsageLogic.isStale(s, now))
    }

    @Test fun aClockBehindThePhoneIsNotStale() {
        val s = snapshot(provider("claude", "Claude", window("five_hour", 10.0)), generatedAt = now.plusSeconds(600))
        assertFalse(WatchUsageLogic.isStale(s, now))
    }

    // ---- complication mapping ----

    @Test fun rangedValueAndShortText() {
        val m = WatchUsageLogic.complicationFor(snapshot(provider("claude", "Claude", window("five_hour", 32.4))), now)!!
        assertEquals(32, m.percent)
        assertEquals("32%", m.percentText)
        assertEquals("5h", m.title)
        assertFalse(m.stale)
    }

    @Test fun percentIsClampedToTheRing() {
        val m = WatchUsageLogic.complicationFor(snapshot(provider("claude", "Claude", window("five_hour", 140.0))), now)!!
        assertEquals(100, m.percent)
        val low = WatchUsageLogic.complicationFor(snapshot(provider("claude", "Claude", window("five_hour", -3.0))), now)!!
        assertEquals(0, low.percent)
    }

    @Test fun staleDataIsMarkedOldOnTheTitle() {
        val old = snapshot(provider("claude", "Claude", window("five_hour", 32.0)), generatedAt = now.minus(Duration.ofHours(6)))
        val m = WatchUsageLogic.complicationFor(old, now)!!
        assertTrue(m.stale)
        assertEquals("old", m.title)
        assertEquals("5h", m.limitTitle)
    }

    @Test fun aCachedProviderIsStaleEvenWhenTheSnapshotIsFresh() {
        val cached = snapshot(provider("claude", "Claude", window("five_hour", 32.0), stale = true))
        assertTrue(WatchUsageLogic.complicationFor(cached, now)!!.stale)
    }

    @Test fun longTextCountsDownToTheReset() {
        val s = snapshot(provider("claude", "Claude", window("five_hour", 32.0)))
        val m = WatchUsageLogic.complicationFor(s, now)!!
        val long = WatchUsageLogic.longText(m, s, now)
        assertEquals("Claude 5h 32% · resets 2h 14m", long.text)
        assertEquals("Claude 5h 32% · resets ", long.prefix)
        assertEquals(now.plus(Duration.ofHours(2).plusMinutes(14)), long.countdownTo)
    }

    @Test fun longTextForStaleDataSaysHowOldItIs() {
        val s = snapshot(provider("claude", "Claude", window("five_hour", 32.0)), generatedAt = now.minus(Duration.ofHours(5)))
        val m = WatchUsageLogic.complicationFor(s, now)!!
        val long = WatchUsageLogic.longText(m, s, now)
        assertEquals("Claude 5h 32% · 5h ago", long.text)
        assertNull(long.countdownTo)
    }

    @Test fun longTextAfterTheResetPassed() {
        val s = snapshot(provider("claude", "Claude", window("five_hour", 80.0, Duration.ofMinutes(-1)), window("weekly", 0.0, Duration.ofMinutes(-1))))
        val m = WatchUsageLogic.complicationFor(s, now)!!
        assertEquals(0, m.percent)
        val long = WatchUsageLogic.longText(m, s, now)
        assertEquals("Claude 5h 0% · reset", long.text)
        assertNull(long.countdownTo)
    }

    @Test fun longTextWithNoResetTime() {
        val s = snapshot(provider("claude", "Claude", window("five_hour", 32.0, resetIn = null)))
        val long = WatchUsageLogic.longText(WatchUsageLogic.complicationFor(s, now)!!, s, now)
        assertEquals("Claude 5h 32% · reset", long.text)
    }

    // ---- text ----

    @Test fun countdownText() {
        assertEquals("12m", WatchUsageLogic.countdown(12 * 60L))
        assertEquals("1m", WatchUsageLogic.countdown(5))
        assertEquals("1h 0m", WatchUsageLogic.countdown(3_600))
        assertEquals("2h 14m", WatchUsageLogic.countdown(2 * 3_600L + 14 * 60 + 59))
        assertEquals("3d 4h", WatchUsageLogic.countdown(3 * 86_400L + 4 * 3_600 + 1_000))
        assertEquals("1m", WatchUsageLogic.countdown(-30))
    }

    @Test fun agoText() {
        assertEquals("now", WatchUsageLogic.ago(Duration.ofSeconds(20)))
        assertEquals("5m ago", WatchUsageLogic.ago(Duration.ofMinutes(5)))
        assertEquals("3h ago", WatchUsageLogic.ago(Duration.ofHours(3).plusMinutes(40)))
        assertEquals("2d ago", WatchUsageLogic.ago(Duration.ofDays(2)))
    }

    @Test fun ringTitles() {
        fun title(id: String, label: String = "Whatever") = ringTitle(WatchWindow(id, label, 1.0))
        assertEquals("5h", title("five_hour"))
        assertEquals("7d", title("weekly"))
        assertEquals("7d", title("weekly_opus"))
        assertEquals("Mo", title("monthly"))
        assertEquals("Day", title("daily"))
        assertEquals("Cred", title("key_limit", "Credits"))
    }

    @Test fun providerTints() {
        assertEquals(0xFFD97757.toInt(), providerTint("claude"))
        assertEquals(0xFFFFFFFF.toInt(), providerTint("openai"))
        assertEquals(0xFFFFFFFF.toInt(), providerTint("something-new"))
    }

    // ---- tile ----

    @Test fun tileShowsTheThreeMostUsedLimitsWithResets() {
        val tile = WatchUsageLogic.tile(demo, now)!!
        assertEquals(3, tile.rows.size)
        assertEquals(listOf("openai" to 71, "claude" to 32, "claude" to 18), tile.rows.map { it.providerId to it.percent })
        assertNotNull(tile.rows[0].resetAt)
        assertFalse(tile.stale)
    }

    /** Claude Ultra and the Codex Pro tiers report no 5-hour window: the weekly leads, then the model window. */
    @Test fun weeklyOnlyPlanLeadsWithTheWeekly() {
        val ultra = provider("claude", "Claude", window("weekly_fable", 9.0), window("weekly", 9.0))
        assertEquals(listOf("weekly", "weekly_fable"), ultra.windows.sortedBy { windowRank(it.id) }.map { it.id })
        val limit = WatchUsageLogic.mostUsed(snapshot(ultra), now)!!
        assertEquals("weekly", limit.window.id)
    }

    @Test fun tileCanShowTwo() {
        assertEquals(2, WatchUsageLogic.tile(demo, now, count = 2)!!.rows.size)
    }

    @Test fun tileMarksStaleDataAndSaysHowOld() {
        val old = snapshot(provider("claude", "Claude", window("five_hour", 32.0)), generatedAt = now.minus(Duration.ofHours(4)))
        val tile = WatchUsageLogic.tile(old, now)!!
        assertTrue(tile.stale)
        assertEquals("4h ago", tile.updatedAgo)
    }

    @Test fun tileDropsAResetThatAlreadyHappened() {
        val s = snapshot(provider("claude", "Claude", window("five_hour", 80.0, Duration.ofMinutes(-2))))
        val row = WatchUsageLogic.tile(s, now)!!.rows.single()
        assertEquals(0, row.percent)
        assertNull(row.resetAt)
    }

    // ---- parsing ----

    @Test fun parsesThePhonePayloadAndIgnoresUnknownFieldsAndSignedOutProviders() {
        val payload = """[
          {"id":"claude","name":"Claude","status":"ok","account":"a@b.c","windows":[{"id":"five_hour","kind":"x","label":"5h","percent":32.0,"resetsAt":"2026-11-28T14:14:00Z","windowSeconds":18000}]},
          {"id":"openai","name":"Codex","status":"not_signed_in"}
        ]"""
        val providers = parseProviders(payload)!!
        assertEquals(listOf("claude"), providers.map { it.id })
        assertEquals(32.0, providers[0].windows[0].percent, 0.0)
    }

    @Test fun accountsAreNamedOnlyWhenAProviderHasSeveral() {
        val providers = parseProviders("""[
          {"id":"openai","name":"ChatGPT","status":"ok","account":"one@example.com"},
          {"id":"openai","name":"ChatGPT","status":"ok","account":"two@example.com"},
          {"id":"claude","name":"Claude","status":"ok","account":"one@example.com"}
        ]""")!!
        assertEquals(listOf("one@example.com", "two@example.com", null), providers.map { accountOf(it, providers)?.full })
    }

    @Test fun anAccountsKeySurvivesAnotherOrder() {
        val one = WatchProvider("openai", "ChatGPT", status = "ok", account = "One@example.com")
        val two = one.copy(account = "work")
        assertEquals(two, listOf(two.copy(), one).find { it.key == two.key })
        assertEquals(two, listOf(one, two.copy()).find { it.key == two.key })
        assertTrue(one.key != two.key)
        // Two computers with an account each that has no name.
        val unnamed = one.copy(account = null)
        assertTrue(unnamed.copy(accountKey = "unknown@a").key != unnamed.copy(accountKey = "unknown@b").key)
        assertTrue(unnamed.copy(sourceClientId = "a").key != unnamed.copy(sourceClientId = "b").key)
    }

    @Test fun badPayloadsParseToNull() {
        assertNull(parseProviders(null))
        assertNull(parseProviders(""))
        assertNull(parseProviders("{not json"))
    }
}
