package com.sahil.meterkat

import com.sahil.meterkat.ui.pageDepth
import com.sahil.meterkat.ui.pageTitle
import com.sahil.meterkat.ui.pageTransition
import com.sahil.meterkat.ui.previousPage
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Test

class PageNavigationTest {
    @Test
    fun backWalksUpTheStack() {
        assertEquals("settings", previousPage("provider:claude"))
        assertEquals("settings", previousPage("clients"))
        assertEquals("settings", previousPage("display"))
        assertEquals("clients", previousPage("devices:abc"))
        assertEquals("usage", previousPage("settings"))
    }

    @Test
    fun everyBackStepGoesOneLevelUp() {
        for (page in listOf("provider:claude", "clients", "display", "devices:abc")) {
            assertEquals(page, pageDepth(page) - 1, pageDepth(previousPage(page)))
        }
        assertEquals(0, pageDepth("usage"))
        assertEquals(0, pageDepth("settings"))
    }

    @Test
    fun titlesFollowThePage() {
        assertEquals("Meterkat", pageTitle("usage"))
        assertEquals("Settings", pageTitle("settings"))
        assertEquals("Devices", pageTitle("devices:abc"))
        assertEquals("Provider", pageTitle("provider:not-a-provider"))
    }

    @Test
    fun transitionsExistForPushPopAndTabSwitch() {
        assertNotNull(pageTransition("settings", "provider:claude", 90))
        assertNotNull(pageTransition("provider:claude", "settings", 90))
        assertNotNull(pageTransition("usage", "settings", 90))
    }
}
