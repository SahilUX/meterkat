package com.sahil.meterkat

import com.sahil.meterkat.domain.DesignMigration
import com.sahil.meterkat.model.ProviderPreferences
import com.sahil.meterkat.model.UsagePreferences
import com.sahil.meterkat.model.usageJson
import kotlinx.serialization.encodeToString
import org.junit.Assert.*
import org.junit.Test

class DesignMigrationTest {
    private val providers = mapOf("claude" to ProviderPreferences(enabled = false, limitThreshold = 65.0))

    @Test
    fun barsMigrateToGraphsOnceAndRecordTheMarker() {
        val saved = UsagePreferences(graphs = false, providers = providers)
        assertTrue(DesignMigration.needed(saved))
        val migrated = DesignMigration.apply(saved)
        assertTrue(migrated.graphs)
        assertEquals(1, migrated.designMigration2026)
        assertFalse(DesignMigration.needed(migrated))
    }

    @Test
    fun graphsStayGraphs() {
        val migrated = DesignMigration.apply(UsagePreferences(graphs = true))
        assertTrue(migrated.graphs)
        assertEquals(1, migrated.designMigration2026)
    }

    @Test
    fun anAlreadyMigratedPreferenceIsLeftAlone() {
        // Someone who somehow has bars after the migration ran is not moved again.
        val done = UsagePreferences(graphs = false, designMigration2026 = 1)
        assertSame(done, DesignMigration.apply(done))
        assertFalse(DesignMigration.apply(done).graphs)
    }

    @Test
    fun usedOrRemainingAndProvidersArePreserved() {
        for (remaining in listOf(true, false)) {
            val saved = UsagePreferences(remaining = remaining, providers = providers)
            val migrated = DesignMigration.apply(saved)
            assertEquals(remaining, migrated.remaining)
            assertEquals(providers, migrated.providers)
        }
    }

    @Test
    fun aStoredPreferenceWithoutTheMarkerDecodesAsNotMigrated() {
        val old = usageJson.decodeFromString<UsagePreferences>("""{"remaining":true,"graphs":false}""")
        assertEquals(0, old.designMigration2026)
        assertTrue(DesignMigration.needed(old))
        val round = usageJson.decodeFromString<UsagePreferences>(usageJson.encodeToString(DesignMigration.apply(old)))
        assertEquals(1, round.designMigration2026)
        assertTrue(round.remaining)
    }

    @Test
    fun savedSystemColoursStillDecodeAndAreDropped() {
        // Builds before 2.8.2 saved "Use system colours" as dynamicColor. It still decodes, the
        // rest is kept, and writing the preferences back leaves the key out.
        val raw = """{"remaining":true,"graphs":true,"dynamicColor":true,"designMigration2026":1,""" +
            """"providers":{"claude":{"enabled":false,"limitAlerts":true,"limitThreshold":65.0,"resetWindows":["five_hour"]}}}"""
        assertTrue(DesignMigration.hasRetiredKeys(raw))
        val old = usageJson.decodeFromString<UsagePreferences>(raw)
        assertTrue(old.remaining)
        assertEquals(providers, old.providers)
        val rewritten = usageJson.encodeToString(DesignMigration.apply(old))
        assertFalse(rewritten.contains("dynamicColor"))
        assertFalse(DesignMigration.hasRetiredKeys(rewritten))
        assertEquals(old, usageJson.decodeFromString<UsagePreferences>(rewritten))
    }

    @Test
    fun currentOrUnreadablePreferencesHaveNoRetiredKeys() {
        assertFalse(DesignMigration.hasRetiredKeys(usageJson.encodeToString(UsagePreferences())))
        assertFalse(DesignMigration.hasRetiredKeys("not json"))
    }
}
