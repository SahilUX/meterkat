package com.sahil.meterkat

import android.content.Context
import android.os.Build
import android.view.View
import android.view.ViewGroup
import androidx.activity.ComponentActivity
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.dp
import com.sahil.meterkat.domain.DemoData
import com.sahil.meterkat.model.UsagePreferences
import com.sahil.meterkat.ui.BrandSwitchRow
import com.sahil.meterkat.ui.DestructiveAction
import com.sahil.meterkat.ui.Haptics
import com.sahil.meterkat.ui.Haptics.Event
import com.sahil.meterkat.ui.MeterkatTheme
import com.sahil.meterkat.ui.ProvidersScreen
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/** Which haptic each control asks for. How it feels needs a real device. */
class HapticSpotsTest {
    @get:Rule val rule = createAndroidComposeRule<ComponentActivity>()
    private val played = mutableListOf<Int>()

    private class Recorder(context: Context, val played: MutableList<Int>) : View(context) {
        override fun performHapticFeedback(feedbackConstant: Int): Boolean = played.add(feedbackConstant)
    }

    private fun show(content: @Composable () -> Unit) {
        lateinit var recorder: View
        rule.runOnUiThread {
            recorder = Recorder(rule.activity, played)
            (rule.activity.window.decorView as ViewGroup).addView(recorder, ViewGroup.LayoutParams(1, 1))
        }
        rule.setContent { MeterkatTheme { CompositionLocalProvider(LocalView provides recorder, content = content) } }
    }

    private fun assertPlayed(vararg events: Event) =
        rule.runOnIdle { assertEquals(events.map { Haptics.constant(it, Build.VERSION.SDK_INT) }, played) }

    @Test fun aSwitchTicksOnAndOff() {
        show {
            var on by remember { mutableStateOf(false) }
            BrandSwitchRow("Alerts", checked = on, onCheckedChange = { on = it })
        }
        rule.onNodeWithText("Alerts").performClick()
        rule.onNodeWithText("Alerts").performClick()
        assertPlayed(Event.TOGGLE_ON, Event.TOGGLE_OFF)
    }

    @Test fun onlyTheFinalConfirmWarns() {
        var removed = 0
        show { DestructiveAction("Remove", "Studio", "Gone for good.") { removed++ } }
        rule.onNodeWithText("Remove Studio").performClick()
        assertPlayed()
        rule.onNodeWithText("Remove").performClick()
        assertPlayed(Event.WARNING)
        assertEquals(1, removed)
    }

    @Test fun draggingAProviderTicksPerRowPassed() {
        var saved = UsagePreferences()
        show { ProvidersScreen(DemoData.state(Instant.now(), saved), {}) { saved = it } }
        val row = rule.onNodeWithText("Claude")
        row.performTouchInput {
            down(center)
            advanceEventTime(viewConfiguration.longPressTimeoutMillis + 100)
            move()
        }
        // Separate steps, so the list lays out again between them as it does under a finger.
        repeat(8) { rule.onRoot().performTouchInput { moveBy(Offset(0f, 24.dp.toPx())) } }
        rule.onRoot().performTouchInput { up() }
        rule.runOnIdle {
            val order = played.map { constant -> Event.entries.first { Haptics.constant(it, Build.VERSION.SDK_INT) == constant } }
            val rows = order.count { it == Event.SELECTION }
            assertTrue("played $order", rows > 0)
            assertEquals(listOf(Event.COMMIT) + List(rows) { Event.SELECTION } + Event.COMMIT, order)
        }
    }
}
