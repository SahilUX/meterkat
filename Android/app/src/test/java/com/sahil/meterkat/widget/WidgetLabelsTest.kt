package com.sahil.meterkat.widget

import org.junit.Assert.assertEquals
import org.junit.Test

class WidgetLabelsTest {
    @Test fun labelsKeepProviderAndTheFullWindowName() {
        assertEquals("GitHub Copilot · Premium requests this month",
            widgetLimitLabel("GitHub Copilot", "Premium requests this month"))
        assertEquals("Claude · Weekly (Sonnet)", widgetLimitLabel("Claude", "Weekly (Sonnet)"))
    }
    @Test fun compactRowsKeepValueAndReset() {
        assertEquals("Session  32%  · resets in 2h", widgetCompactRow("Session", "32%", "Resets in 2h"))
        assertEquals("Codex · Weekly  68%  · reset time unavailable", widgetCompactRow("Codex · Weekly", "68%", "Reset time unavailable"))
    }
}
