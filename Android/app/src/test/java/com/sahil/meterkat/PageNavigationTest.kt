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
        assertEquals("settings", previousPage("clients"))
        assertEquals("clients", previousPage("client:abc"))
        assertEquals("client:abc", previousPage("devices:abc"))
        assertEquals("settings", previousPage("providers"))
        assertEquals("providers", previousPage("provider:claude"))
        assertEquals("settings", previousPage("alerts"))
        assertEquals("alerts", previousPage("alerts:claude"))
        assertEquals("provider:claude", previousPage("provider-alerts:claude"))
        assertEquals(3, pageDepth("provider-alerts:claude"))
        assertEquals("Claude alerts", pageTitle("provider-alerts:claude"))
        assertEquals("settings", previousPage("about"))
        assertEquals("settings", previousPage("display"))
        assertEquals("usage", previousPage("settings"))
    }

    @Test
    fun pagesSitAtTheirDepth() {
        assertEquals(0, pageDepth("usage"))
        assertEquals(0, pageDepth("settings"))
        for (page in listOf("clients", "providers", "alerts", "display", "about")) assertEquals(page, 1, pageDepth(page))
        for (page in listOf("client:abc", "provider:claude", "alerts:claude")) assertEquals(page, 2, pageDepth(page))
        assertEquals(3, pageDepth("devices:abc"))
    }

    @Test
    fun everyBackStepGoesOneLevelUp() {
        val pages = listOf(
            "clients", "client:abc", "devices:abc", "providers", "provider:claude", "alerts", "alerts:claude", "about",
        )
        for (page in pages) assertEquals(page, pageDepth(page) - 1, pageDepth(previousPage(page)))
    }

    @Test
    fun titlesFollowThePage() {
        assertEquals("Meterkat", pageTitle("usage"))
        assertEquals("Settings", pageTitle("settings"))
        assertEquals("Clients", pageTitle("clients"))
        assertEquals("Studio", pageTitle("client:abc") { if (it == "abc") "Studio" else null })
        assertEquals("Client", pageTitle("client:gone"))
        assertEquals("Devices", pageTitle("devices:abc"))
        assertEquals("Providers", pageTitle("providers"))
        assertEquals("Alerts", pageTitle("alerts"))
        assertEquals("Appearance", pageTitle("display"))
        assertEquals("Claude", pageTitle("provider:claude"))
        assertEquals("Claude alerts", pageTitle("alerts:claude"))
        assertEquals("Provider", pageTitle("provider:not-a-provider"))
        assertEquals("Alerts", pageTitle("alerts:not-a-provider"))
    }

    @Test
    fun transitionsExistForPushPopAndTabSwitch() {
        assertNotNull(pageTransition("providers", "provider:claude", 90))
        assertNotNull(pageTransition("alerts:claude", "alerts", 90))
        assertNotNull(pageTransition("usage", "settings", 90))
    }
}
