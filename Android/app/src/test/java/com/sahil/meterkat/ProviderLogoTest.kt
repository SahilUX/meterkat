package com.sahil.meterkat

import com.sahil.meterkat.model.providerNames
import com.sahil.meterkat.ui.providerLogoResource
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test

class ProviderLogoTest {
    @Test
    fun everyProviderHasAMark() {
        for (id in providerNames.keys) assertNotNull("No logo for provider $id", providerLogoResource(id))
    }

    @Test
    fun marksMatchTheIPhoneArtwork() {
        val swift = File("../../Shared/ProviderLogo.swift")
        assumeTrue("Shared/ProviderLogo.swift not in this checkout", swift.exists())
        val artwork = swiftArtwork(swift.readText())
        assertEquals(
            "The iPhone and Android apps must list the same providers",
            providerNames.keys,
            artwork.keys,
        )
        for ((id, data) in artwork) {
            assertEquals("provider_$id.xml", data, pathData(File("src/main/res/drawable/provider_$id.xml")))
        }
        // The Wear OS app carries its own copy of the Claude mark.
        assertEquals(artwork.getValue("claude"), pathData(File("../wear/src/main/res/drawable/provider_claude.xml")))
    }

    @Test
    fun marksUseNonZeroFillInTheSameBoxAsTheIPhone() {
        for (id in providerNames.keys) {
            val xml = File("src/main/res/drawable/provider_$id.xml").readText()
            assertTrue(id, xml.contains("android:viewportWidth=\"24\"") && xml.contains("android:viewportHeight=\"24\""))
            assertTrue("$id sets a fill type; the iPhone fills non-zero", !xml.contains("fillType"))
        }
    }

    private fun pathData(file: File): String =
        Regex("android:pathData=\"([^\"]*)\"").find(file.readText())!!.groupValues[1]

    /**
     * The `artwork` table in ProviderLogo.swift, with Swift's string rules applied: a multi-line
     * literal drops the closing delimiter's indentation from every line, and a trailing backslash
     * joins a line to the next with no separator. Spaces beyond the indentation are kept, and they
     * are what separates numbers in the path.
     */
    private fun swiftArtwork(source: String): Map<String, String> {
        val start = source.indexOf("private static let artwork")
        val lines = source.substring(start).lines()
        val result = linkedMapOf<String, String>()
        val entry = Regex("""^\s*"(\w+)": \("[^"]*", (.*)$""")
        var i = 0
        while (i < lines.size && !lines[i].startsWith("    ]")) {
            val match = entry.find(lines[i])
            if (match == null) {
                i++
                continue
            }
            val (id, rest) = match.destructured
            if (rest.startsWith("\"\"\"")) {
                val body = mutableListOf<String>()
                i++
                while (!lines[i].trim().startsWith("\"\"\"")) body += lines[i++]
                val indent = lines[i].length - lines[i].trimStart().length
                val text = StringBuilder()
                for (line in body) {
                    val kept = line.substring(indent)
                    if (kept.endsWith("\\")) text.append(kept.dropLast(1)) else text.append(kept).append('\n')
                }
                result[id] = text.toString().trimEnd('\n')
            } else {
                result[id] = Regex(""""([^"]*)"\)""").find(rest)!!.groupValues[1]
            }
            i++
        }
        return result
    }
}
