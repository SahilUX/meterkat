package com.sahil.meterkat

import com.sahil.meterkat.brand.providerLogoPalette
import com.sahil.meterkat.ui.providerColor
import androidx.compose.ui.graphics.toArgb
import org.junit.Assert.*
import org.junit.Test
import kotlin.math.pow

class ProviderLogoColorTest {
    @Test fun everyProviderHasContrastingLightAndDarkLogoColors() {
        val ids = com.sahil.meterkat.model.providerNames.keys
        assertEquals(ids, providerLogoPalette.keys)
        for (id in ids) for (dark in listOf(false, true)) {
            val rgb = providerColor(id, dark).toArgb()
            val ground = if (dark) 0x111111 else 0xFFFFFF
            assertTrue("$id dark=$dark", contrast(rgb, ground) >= 3)
        }
        for (step in 0..100) {
            val t = step / 100.0
            val rgb = listOf(0x42 to 0xEA, 0x85 to 0x43, 0xF4 to 0x35).fold(0) { rgb, (a, b) ->
                (rgb shl 8) or (a * (1 - t) + b * t).toInt()
            }
            assertTrue(contrast(rgb, 0xFFFFFF) >= 3)
            assertTrue(contrast(rgb, 0x111111) >= 3)
        }
    }

    private fun luminance(rgb: Int): Double {
        val c = listOf(16, 8, 0).map { shift ->
            val v = ((rgb shr shift) and 255) / 255.0
            if (v <= .04045) v / 12.92 else ((v + .055) / 1.055).pow(2.4)
        }
        return c[0] * .2126 + c[1] * .7152 + c[2] * .0722
    }
    private fun contrast(a: Int, b: Int): Double {
        val x = luminance(a)
        val y = luminance(b)
        return (maxOf(x, y) + .05) / (minOf(x, y) + .05)
    }
}
