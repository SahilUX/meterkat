package com.sahil.meterkat.ui

import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.runtime.remember
import androidx.compose.runtime.Composable
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalView
import com.sahil.meterkat.domain.BarSlide
import com.sahil.meterkat.domain.ChartHaptics

/** Observe without consuming until a deliberate slide wins; child buttons retain semantics. */
@Composable
internal fun Modifier.barSlide(
    overflow: () -> Boolean = { false },
    item: (Float) -> Int?,
    preview: (Int?) -> Unit,
    select: (Int) -> Unit,
    move: (Float?) -> Unit = {},
    hapticPolicy: ChartHaptics? = null,
): Modifier {
    val ownedHaptics = remember { ChartHaptics() }
    val currentHaptics = rememberUpdatedState(hapticPolicy ?: ownedHaptics)
    val currentItem = rememberUpdatedState(item)
    val currentPreview = rememberUpdatedState(preview)
    val currentSelect = rememberUpdatedState(select)
    val currentOverflow = rememberUpdatedState(overflow)
    val currentMove = rememberUpdatedState(move)
    val view = LocalView.current
    return pointerInput(Unit) {
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
            var active = false
            var cancelled = false
            val haptics = currentHaptics.value
            haptics.update(currentItem.value(down.position.x)?.toDouble(), time = System.nanoTime() / 1e9)
            try {
                while (true) {
                    val event = awaitPointerEvent(PointerEventPass.Initial)
                    val change = event.changes.firstOrNull { it.id == down.id } ?: break
                    val delta = change.position - down.position
                    if (event.changes.size > 1 || BarSlide.cancelled(change.position.y, size.height.toFloat(), 24 * density))
                        cancelled = true
                    if (!active && !cancelled) {
                        if (change.isConsumed || kotlin.math.abs(delta.y) > viewConfiguration.touchSlop)
                            cancelled = true
                        else if (BarSlide.activates(currentOverflow.value(), change.uptimeMillis - down.uptimeMillis,
                                delta.x / density, delta.y / density)) active = true
                        else if (currentOverflow.value() && delta.getDistance() > viewConfiguration.touchSlop)
                            cancelled = true
                    }
                    if (active) {
                        // Compose reports a gesture the system took away as an already consumed release.
                        if (change.isConsumed) cancelled = true
                        change.consume()
                        currentMove.value(if (cancelled || !change.pressed) null else change.position.x)
                        val index = if (cancelled) null else currentItem.value(change.position.x)
                        currentPreview.value(index)
                        if (index != null) haptics.update(index.toDouble(), time = System.nanoTime() / 1e9)?.let {
                            ChartFeedback.perform(view, it)
                        }
                        if (!change.pressed) {
                            if (index != null) currentSelect.value(index)
                            break
                        }
                    } else if (!change.pressed) break
                }
            } finally { currentPreview.value(null); currentMove.value(null); haptics.update(null, time = System.nanoTime() / 1e9) }
        }
    }
}
