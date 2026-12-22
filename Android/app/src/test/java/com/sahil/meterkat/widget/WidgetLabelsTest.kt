package com.sahil.meterkat.widget

import org.junit.Assert.assertEquals
import org.junit.Test

class WidgetLabelsTest {
    @Test fun labelsKeepProviderAndTheFullWindowName() {
        assertEquals("GitHub Copilot · Premium requests this month",
            widgetLimitLabel("GitHub Copilot", "Premium requests this month"))
        assertEquals("Claude · Weekly (Sonnet)", widgetLimitLabel("Claude", "Weekly (Sonnet)"))
    }
}
