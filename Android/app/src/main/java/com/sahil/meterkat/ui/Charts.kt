package com.sahil.meterkat.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import com.sahil.meterkat.domain.ChartHaptics
import com.sahil.meterkat.domain.ChartReading
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.layout
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.material3.Text
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.Alignment
import com.sahil.meterkat.domain.ChartScale
import com.sahil.meterkat.domain.ChartSummary
import com.sahil.meterkat.domain.ShownValue
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.sahil.meterkat.domain.UsageProjection
import com.sahil.meterkat.model.*
import java.time.Instant

/**
 * The usage graph, the instrument for every window (`docs/design-system.md`): an ink actual line
 * over an amber area, a dashed ink projection, a dotted even-pace line and an amber "now" point.
 * It has no container.
 */
@Composable
fun UsageChart(
    window: UsageWindow,
    points: List<List<Double>>,
    remaining: Boolean,
    now: Instant,
    modifier: Modifier = Modifier,
    allowProjection: Boolean = true,
    predictionData: com.sahil.meterkat.model.UsagePredictionData? = null,
    providerName: String? = null,
    updatedAt: Instant? = null,
) {
    val colors = MaterialTheme.meterkat
    val ink = colors.ink
    val secondary = colors.inkSecondary
    val faint = colors.inkFaint
    val amber = colors.amber
    val areaAlpha = if (colors.dark) .34f else .28f
    val reset = instant(window.resetsAt)
    val start = reset?.let { r ->
        window.windowSeconds?.takeIf { it > 0 }?.let { r.minusSeconds(it) }
    }
    val cyclePoints =
        points
            .filter {
                it.size >= 2 &&
                    it[0].isFinite() &&
                    it[1].isFinite() &&
                    it[0] <= now.epochSecond &&
                    (start == null || it[0] >= start.epochSecond)
            }
            .sortedBy { it[0] }
    val used = window.reportedPercent(now)
    val resetPassed = reset != null && reset <= now
    val hasHistory = cyclePoints.size >= 2
    val summary =
        ChartSummary.spoken(
            providerName,
            window.title,
            ShownValue.of(used, remaining),
            remaining,
            reset?.let { it.epochSecond - now.epochSecond },
            updatedAt?.let { (now.epochSecond - it.epochSecond).coerceAtLeast(0) },
            hasHistory || resetPassed,
        )
    if (resetPassed || !hasHistory) {
        Box(
            modifier.clearAndSetSemantics { contentDescription = summary },
            contentAlignment = Alignment.Center,
        ) {
            Text(
                if (resetPassed) "This window has reset. Pull to refresh." else "Not enough history yet",
                style = MaterialTheme.typography.bodySmall,
                color = secondary,
                textAlign = TextAlign.Center,
            )
        }
        return
    }
    val projection = if (allowProjection) predictionData?.let { UsageProjection.from(it, window, now) }
        ?: UsageProjection.make(window, cyclePoints, now) else null
    val begin = start?.epochSecond?.toDouble()
        ?: cyclePoints.firstOrNull()?.get(0)
        ?: now.minusSeconds(86400).epochSecond.toDouble()
    val end = reset?.epochSecond?.toDouble()?.takeIf { it > begin }
        ?: now.epochSecond.toDouble().coerceAtLeast(begin + 1)
    val nowEpoch = now.epochSecond.toDouble()
    val longWindow = (window.windowSeconds ?: (end - begin).toLong()) > 36 * 3_600
    val zone = java.time.ZoneId.systemDefault()
    val axisFormat = java.time.format.DateTimeFormatter.ofPattern(if (longWindow) "MMM d" else "h a").withZone(zone)
    fun axisLabel(epoch: Double) = axisFormat.format(Instant.ofEpochSecond(epoch.toLong()))

    // Where the projection ends, as a used percentage (it can pass the limit).
    val projectedEnd: Double? =
        projection?.let {
            (if (it.runsOutAt != null) maxOf(it.projectedAtReset, 100.0) else it.projectedAtReset)
                .coerceAtLeast(0.0)
        }
    val highest = maxOf(used, cyclePoints.maxOf { it[1] }, projectedEnd ?: 0.0)
    val scaleMax = if (remaining) 100.0 else ChartScale.max(highest)

    val measurer = rememberTextMeasurer()
    val axisStyle = MaterialTheme.typography.bodySmall.copy(color = secondary)
    val limitLabel = if (scaleMax > 100.0) "Limit" else "100%"
    val gutterText = listOf(limitLabel, "0%").map { measurer.measure(it, axisStyle) }
    val gutterPx = gutterText.maxOf { it.size.width } + with(LocalDensity.current) { 8.dp.toPx() }
    val labelHeightPx = gutterText.first().size.height
    val density = LocalDensity.current.density
    var inspectedAt by remember(window.id) { mutableStateOf<Double?>(null) }
    var fingerY by remember(window.id) { mutableStateOf(0f) }
    val view = LocalView.current
    val haptics = remember(window.id) { ChartHaptics() }
    // Landmarks that get the stronger tick: Now, the end of the even-pace line, the forecast run-out.
    val runsOutEpoch = projection?.runsOutAt?.epochSecond?.toDouble()
    val notable = remember(nowEpoch, start, begin, end, runsOutEpoch) {
        buildList {
            add(nowEpoch)
            if (start != null) add(end)
            runsOutEpoch?.takeIf { it > begin && it < end }?.let(::add)
        }
    }
    val sampleTimes = remember(points, now, window) { cyclePoints.map { it[0] } }
    fun tick(time: Double?) {
        val step = time?.let {
            ChartHaptics.step(it, begin..end, sampleTimes, notable)
        }
        val result = haptics.update(step, notable = step != null && step in notable, time = System.nanoTime() / 1e9)
        if (result != null) ChartFeedback.perform(view, result)
    }
    val reading =
        remember(cyclePoints, nowEpoch, used, projectedEnd, runsOutEpoch, end, remaining) {
            ChartReading(
                actual = cyclePoints.map { it[0] to it[1] } + (nowEpoch to used),
                forecast =
                    when {
                        projectedEnd == null || end <= nowEpoch -> emptyList()
                        // Remaining hits zero where the limit runs out, and stays there.
                        remaining && runsOutEpoch != null ->
                            listOf(nowEpoch to used, runsOutEpoch to 100.0, end to 100.0)
                        else -> listOf(nowEpoch to used, end to projectedEnd)
                    },
            )
        }
    fun inspect(at: Offset, width: Float) {
        val right = 8.dp.value * density
        val plotWidth = (width - gutterPx - right).coerceAtLeast(1f)
        val fraction = ((at.x - gutterPx) / plotWidth).coerceIn(0f, 1f)
        val time = reading.clamp(begin + (end - begin) * fraction)
        inspectedAt = time
        fingerY = at.y
        tick(time)
    }
    fun endInspection() {
        inspectedAt = null
        tick(null)
    }
    // The gesture block outlives recompositions (a refresh moves Now and the data), so it
    // reads the newest callbacks through these instead of the ones it started with.
    val currentInspect by rememberUpdatedState<(Offset, Float) -> Unit>({ at, w -> inspect(at, w) })
    val currentEnd by rememberUpdatedState<() -> Unit>({ endInspection() })
    Box(
        modifier.pointerInput(begin, end, gutterPx) {
            detectHorizontalDragGestures(
                onDragStart = { currentInspect(it, size.width.toFloat()) },
                onDragEnd = { currentEnd() },
                onDragCancel = { currentEnd() },
                onHorizontalDrag = { change, _ ->
                    change.consume()
                    currentInspect(change.position, size.width.toFloat())
                },
            )
        }.clearAndSetSemantics { contentDescription = summary }
    ) {
        Canvas(Modifier.fillMaxSize()) {
            val left = gutterPx
            val right = 8.dp.toPx()
            val top = labelHeightPx / 2f + 2.dp.toPx()
            val bottomAxis = labelHeightPx + 8.dp.toPx()
            val width = (size.width - left - right).coerceAtLeast(1f)
            val height = (size.height - top - bottomAxis).coerceAtLeast(1f)
            // [usedPercent] is always a used percentage; remaining mode flips it here.
            fun y(usedPercent: Double): Float {
                val v = ShownValue.plotted(usedPercent, remaining, scaleMax)
                return top + height * (1 - v / scaleMax).toFloat()
            }
            fun x(epoch: Double) =
                left + width * ((epoch - begin) / (end - begin)).coerceIn(0.0, 1.0).toFloat()
            val gridWidth = 1.dp.toPx()
            // Remaining mode runs from 100% (top) down to 0% (bottom) too.
            val y100 = top + height * (1 - 100.0 / scaleMax).toFloat()
            val y0 = top + height
            listOf(y100, y0).forEach { drawLine(faint, Offset(left, it), Offset(left + width, it), gridWidth) }
            fun label(text: String, at: Float) {
                val m = measurer.measure(text, axisStyle)
                drawText(m, topLeft = Offset(0f, (at - m.size.height / 2f).coerceAtLeast(0f)))
            }
            label(limitLabel, y100)
            label("0%", y0)
            // Bottom axis: window start, "Now", reset. "Now" is dropped when it would collide.
            val bottomY = y0 + 6.dp.toPx()
            val startText = measurer.measure(axisLabel(begin), axisStyle)
            drawText(startText, topLeft = Offset(left, bottomY))
            val endText = reset?.let { measurer.measure(axisLabel(end), axisStyle) }
            endText?.let { drawText(it, topLeft = Offset(left + width - it.size.width, bottomY)) }
            val nowText = measurer.measure("Now", axisStyle)
            val nowXc = x(nowEpoch)
            val nowLeft = (nowXc - nowText.size.width / 2f).coerceIn(left, left + width - nowText.size.width)
            val gap = 8.dp.toPx()
            if (nowLeft > left + startText.size.width + gap &&
                nowLeft + nowText.size.width < left + width - (endText?.size?.width ?: 0) - gap
            ) drawText(nowText, topLeft = Offset(nowLeft, bottomY))

            if (start != null)
                drawLine(
                    secondary,
                    Offset(x(begin), y(0.0)),
                    Offset(x(end), y(100.0)),
                    1.5.dp.toPx(),
                    cap = StrokeCap.Round,
                    pathEffect = PathEffect.dashPathEffect(floatArrayOf(0.5.dp.toPx(), 4.dp.toPx())),
                )

            val actual =
                (cyclePoints.map { x(it[0]) to y(it[1]) } +
                    if (cyclePoints.last()[0] < nowEpoch) listOf(x(nowEpoch) to y(used)) else emptyList())
            val line = Path().apply { actual.forEachIndexed { i, (px, py) -> if (i == 0) moveTo(px, py) else lineTo(px, py) } }
            val area = Path().apply {
                addPath(line)
                lineTo(actual.last().first, y0)
                lineTo(actual.first().first, y0)
                close()
            }
            drawPath(area, amber.copy(alpha = areaAlpha))
            drawPath(line, ink, style = Stroke(width = 2.5.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))

            val nowX = x(nowEpoch)
            val nowY = y(used)
            if (projection != null && projectedEnd != null) {
                var endX = x(end)
                var endUsed: Double = projectedEnd
                if (remaining) {
                    // Remaining hits zero where the limit runs out.
                    projection.runsOutAt?.epochSecond?.toDouble()?.let {
                        endX = x(it)
                        endUsed = 100.0
                    }
                } else if (projectedEnd > scaleMax && projectedEnd > used) {
                    // Past the top of the scale: stop where the line meets it.
                    val t = ((scaleMax - used) / (projectedEnd - used)).toFloat()
                    endX = nowX + (endX - nowX) * t
                    endUsed = scaleMax
                }
                drawLine(
                    ink,
                    Offset(nowX, nowY),
                    Offset(endX, y(endUsed)),
                    1.5.dp.toPx(),
                    pathEffect = PathEffect.dashPathEffect(floatArrayOf(5.dp.toPx(), 4.dp.toPx())),
                )
            }
            inspectedAt?.let { time ->
                val value = reading.usedAt(time).coerceAtMost(scaleMax)
                drawLine(secondary, Offset(x(time), top), Offset(x(time), y0), 1.dp.toPx())
                drawCircle(ink, 4.dp.toPx(), Offset(x(time), y(value)))
            }
            drawCircle(ink, 6.5.dp.toPx(), Offset(nowX, nowY))
            drawCircle(amber, 4.5.dp.toPx(), Offset(nowX, nowY))
        }
        inspectedAt?.let { time ->
            Text(
                reading.label(time, remaining, zone),
                Modifier.layout { measurable, constraints ->
                        val leading = gutterPx.toInt()
                        val label =
                            measurable.measure(
                                constraints.copy(
                                    minWidth = 0,
                                    minHeight = 0,
                                    maxWidth = (constraints.maxWidth - leading).coerceAtLeast(0),
                                )
                            )
                        layout(constraints.maxWidth, constraints.maxHeight) {
                            // At the top of the graph, or higher when the finger is there.
                            val aboveFinger = (fingerY - 32.dp.toPx() - label.height).toInt()
                            label.place(leading, minOf(0, aboveFinger))
                        }
                    }
                    .clip(CircleShape)
                    .background(colors.ground)
                    .padding(horizontal = 8.dp, vertical = 4.dp),
                style = MaterialTheme.typography.bodySmall,
                color = ink,
            )
        }
    }
}

/** The graph key, shown once per screen: "Solid: so far · Dashed: forecast · Dotted: even pace". */
@Composable
fun UsageLegend(modifier: Modifier = Modifier) {
    Text(
        ChartSummary.LEGEND,
        modifier,
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.meterkat.inkSecondary,
    )
}
