package com.sahil.meterkat

import com.sahil.meterkat.model.ProviderUsage
import com.sahil.meterkat.model.UsageSnapshot
import com.sahil.meterkat.model.usageJson
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** `untested` is optional: true only for providers never checked against a real account. */
class UntestedTest {
    private fun provider(fields: String): ProviderUsage =
        usageJson.decodeFromString<UsageSnapshot>(
            """{"generatedAt":"2026-12-01T00:00:00Z","providers":[{"id":"cursor","name":"Cursor",$fields"status":"ok"}]}"""
        ).providers.single()

    @Test fun untestedTrueIsDecoded() {
        assertTrue(provider(""""untested":true,""").untested == true)
    }

    @Test fun olderCompanionWithoutTheFieldIsNotUntested() {
        assertFalse(provider("").untested == true)
    }

    @Test fun untestedNullIsTolerated() {
        assertFalse(provider(""""untested":null,""").untested == true)
    }
}
