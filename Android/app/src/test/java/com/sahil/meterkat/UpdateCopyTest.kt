package com.sahil.meterkat

import com.sahil.meterkat.domain.NoteBlock
import com.sahil.meterkat.domain.ReleaseNotes
import com.sahil.meterkat.domain.UpdateCopy
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class UpdateCopyTest {
    @Test
    fun headingsAndChangelogLinksStayOut() {
        val notes = ReleaseNotes.parse("## What's Changed\n- New look for every screen\n- Fixes the graph\n\n**Full Changelog**: https://example.com/compare")
        assertEquals(listOf("New look for every screen", "Fixes the graph"), UpdateCopy.whatsNew(notes))
    }

    @Test
    fun oneSentenceReadsAsWhatsNewWithTheSentence() {
        assertEquals("What's new: A calmer look.", UpdateCopy.summary(listOf("A calmer look.")))
        assertNull(UpdateCopy.summary(listOf("One", "Two")))
        assertNull(UpdateCopy.summary(emptyList()))
    }

    @Test
    fun theTitleHasNoVersionNumber() {
        assertEquals("A new version of Meterkat is ready", UpdateCopy.TITLE)
        assertEquals("Version 2.8.0 · 12 MB", UpdateCopy.detail("2.8.0", "12 MB"))
        assertEquals("Version 2.8.0", UpdateCopy.detail("2.8.0", null))
    }

    @Test
    fun listLimitIsApplied() {
        val blocks = (1..10).map { NoteBlock.Bullet("Line $it") }
        assertEquals(6, UpdateCopy.whatsNew(blocks).size)
    }
}

class ResetLineTest {
    private val zone = java.time.ZoneId.of("UTC")
    private val now = java.time.Instant.parse("2026-12-05T10:00:00Z")

    @Test
    fun laterTodayShowsOnlyTheTime() {
        val line = com.sahil.meterkat.domain.UsageFormat.resetLine(now.plusSeconds(2 * 3600 + 10 * 60), now, zone, java.util.Locale.US)
        assertEquals("Resets 12:10 PM · in 2h 10m", line)
    }

    @Test
    fun anotherDayShowsTheWeekdayAndCountdown() {
        val line = com.sahil.meterkat.domain.UsageFormat.resetLine(now.plusSeconds(3 * 86_400 + 21 * 3600), now, zone, java.util.Locale.US)
        assertEquals("Resets Wed 7:00 AM · in 3d 21h", line)
    }

    @Test
    fun aPassedResetHasNoLine() {
        assertNull(com.sahil.meterkat.domain.UsageFormat.resetLine(now.minusSeconds(5), now, zone, java.util.Locale.US))
    }
}
