package com.sahil.meterkat.wear

import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Test

class WearPresentationTest {
    private val now = Instant.parse("2026-12-05T12:00:00Z")
    private val window = WatchWindow("weekly", "Weekly", 42.0, "2026-12-05T14:14:00Z")
    private val provider = WatchProvider("claude", "Claude", status = "ok")

    @Test fun resetLabelsHandleFuturePassedAndUnknownTimes() {
        assertEquals("Resets in 2h 14m", wearReset(window, now))
        assertEquals("This window has reset. Refresh on your phone.", wearReset(window, now.plusSeconds(9000)))
        assertEquals("Reset time unavailable", wearReset(window.copy(resetsAt = null), now))
    }

    @Test fun cachedStatusIncludesAgeAndProviderStaleness() {
        assertEquals("Synced · 2m ago", syncStatus(listOf(provider), now.minusSeconds(120).toString(), now))
        assertEquals("Cached · 4h ago", syncStatus(listOf(provider), now.minusSeconds(14400).toString(), now))
        assertEquals("Cached · 2m ago", syncStatus(listOf(provider.copy(stale = true)), now.minusSeconds(120).toString(), now))
        assertEquals("No sync time", syncStatus(listOf(provider), "bad date", now))
    }
}
