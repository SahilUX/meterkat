package com.sahil.meterkat

import com.sahil.meterkat.domain.BackgroundUse
import com.sahil.meterkat.model.ProviderPreferences
import com.sahil.meterkat.model.UsagePreferences
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class BackgroundUseTest {
    @Test
    fun `the warning goes away only once the app is unrestricted`() {
        assertNull(BackgroundUse.of(exempt = true, restricted = false).warning)
        assertNotNull(BackgroundUse.of(exempt = false, restricted = false).warning)
        assertEquals(BackgroundUse.Off, BackgroundUse.of(exempt = true, restricted = true))
    }

    @Test
    fun `it matters with an alert on or a widget placed`() {
        val off = ProviderPreferences(enabled = true, limitAlerts = false, resetWindows = emptySet())
        fun prefs(provider: ProviderPreferences) = UsagePreferences(providers = mapOf("claude" to provider))
        assertFalse(BackgroundUse.matters(prefs(off), hasWidgets = false))
        assertTrue(BackgroundUse.matters(prefs(off), hasWidgets = true))
        assertTrue(BackgroundUse.matters(prefs(off.copy(limitAlerts = true)), hasWidgets = false))
        assertTrue(BackgroundUse.matters(prefs(off.copy(resetWindows = setOf("weekly"))), hasWidgets = false))
        assertFalse(BackgroundUse.matters(prefs(off.copy(enabled = false, limitAlerts = true)), hasWidgets = false))
    }
}
