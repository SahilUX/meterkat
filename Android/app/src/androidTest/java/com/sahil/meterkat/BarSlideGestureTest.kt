package com.sahil.meterkat

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.TouchInjectionScope
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.dp
import com.sahil.meterkat.ui.barSlide
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test

class BarSlideGestureTest {
    @get:Rule val rule = createComposeRule()
    private val selected = mutableListOf<Int>()
    private var preview: Int? = null

    private fun slide(end: TouchInjectionScope.() -> Unit) {
        rule.setContent {
            Box(Modifier.size(200.dp, 48.dp).testTag("bar").barSlide(
                item = { x -> if (x < 100) 0 else 1 }, preview = { preview = it }, select = { selected += it }))
        }
        rule.onNodeWithTag("bar").performTouchInput {
            down(centerLeft)
            moveTo(center)
            moveTo(centerRight)
        }
        rule.runOnIdle { assertEquals(1, preview) }
        rule.onNodeWithTag("bar").performTouchInput(end)
        rule.runOnIdle { assertNull(preview) }
    }

    @Test fun liftingTheFingerSelects() {
        slide { up() }
        assertEquals(listOf(1), selected)
    }

    @Test fun aSlideTheSystemTakesAwaySelectsNothing() {
        slide { cancel() }
        assertEquals(emptyList<Int>(), selected)
    }
}
