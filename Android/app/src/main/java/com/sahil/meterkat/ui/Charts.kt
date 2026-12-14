package com.sahil.meterkat.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.*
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
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import com.sahil.meterkat.domain.Projection
import androidx.compose.ui.graphics.Color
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
 * Legacy: only the widget configuration preview still draws this. The app has no bars (2026
 * design). The pace bar: an 8dp bar (a tint track, a tint fill) with a marker for how far through the window
 * time is, and a shaded stretch where the projection says the limit will be used up before reset.
 */
@Composable
fun PaceBar(
    window: UsageWindow,
    remaining: Boolean,
    tint: Color,
    now: Instant,
    projection: Projection? = null,
) {
    val used = window.effectivePercent(now)
    val fill = if (remaining) 100 - used else used
    val marker = window.elapsed(now)?.let { if (remaining) 1 - it else it }
    val track = tint.copy(alpha = .22f)
    val ink = MaterialTheme.colorScheme.onSurface
    val edge = MaterialTheme.colorScheme.surface
    val shade = tint.copy(alpha = .3f)
    // The stretch the projection says will be used before the reset, as fractions of the bar.
    val shaded: ClosedFloatingPointRange<Float>? =
        projection?.takeIf { it.runsOutAt != null }?.let {
            val projected = it.projectedAtReset.coerceIn(0.0, 100.0)
            val range = if (remaining) (100 - projected)..fill else used..maxOf(projected, used)
            (range.start / 100).toFloat()..(range.endInclusive / 100).toFloat()
        }
    Canvas(
        Modifier.fillMaxWidth().height(18.dp).semantics {
            contentDescription =
                "${percent(fill)} ${if(remaining)"remaining" else "used"}${marker?.let {", even pace ${percent(it*100)}"}.orEmpty()}${if (shaded != null) ", projected to run out before reset" else ""}"
        }
    ) {
        val barHeight = 8.dp.toPx()
        val top = (size.height - barHeight) / 2
        val corner = CornerRadius(barHeight / 2)
        fun bar(color: Color, from: Float, to: Float) =
            drawRoundRect(
                color,
                topLeft = Offset(size.width * from, top),
                size = Size(size.width * (to - from).coerceAtLeast(0f), barHeight),
                cornerRadius = corner,
            )
        bar(track, 0f, 1f)
        shaded?.let { bar(shade, it.start, it.endInclusive) }
        if (fill > 0) bar(tint, 0f, (maxOf(fill, 2.0) / 100).toFloat())
        marker?.let {
            val x = (size.width * it.toFloat()).coerceIn(1.5.dp.toPx(), size.width - 1.5.dp.toPx())
            val round = CornerRadius(2.5.dp.toPx())
            drawRoundRect(edge, Offset(x - 2.5.dp.toPx(), 0f), Size(5.dp.toPx(), size.height), round)
            drawRoundRect(ink, Offset(x - 1.5.dp.toPx(), 1.dp.toPx()), Size(3.dp.toPx(), size.height - 2.dp.toPx()), CornerRadius(1.5.dp.toPx()))
        }
    }
}

/**
 * The usage graph, the instrument for every window (`docs/design-system.md`): an ink actual line
 * over an amber area, a dashed ink projection, a dotted even-pace line and an amber "now" point.
 * It has no container. Provider tints no longer colour it, so [tint] is ignored (it stays so the
 * widget configuration preview keeps compiling until the widgets are redesigned).
 */
@Composable
fun UsageChart(
    window: UsageWindow,
    points: List<List<Double>>,
    remaining: Boolean,
    @Suppress("UNUSED_PARAMETER") tint: Color = Color.Unspecified,
    now: Instant,
    modifier: Modifier = Modifier,
    allowProjection: Boolean = true,
    predictionData: com.sahil.meterkat.model.UsagePredictionData? = null,
    onInspectionChange: (String?) -> Unit = {},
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
    fun valueAt(time: Double): Double {
        val first = cyclePoints.first()
        if (time <= first[0]) return first[1]
        for ((a, b) in cyclePoints.zipWithNext()) {
            if (time <= b[0]) {
                val span = b[0] - a[0]
                if (span <= 0) return b[1]
                val fraction = (time - a[0]) / span
                return a[1] + (b[1] - a[1]) * fraction
            }
        }
        val last = cyclePoints.last()
        if (time >= nowEpoch) return used
        val span = (nowEpoch - last[0]).coerceAtLeast(1.0)
        return last[1] + (used - last[1]) * ((time - last[0]) / span).coerceIn(0.0, 1.0)
    }
    fun inspectionLabel(time: Double): String {
        val value = valueAt(time)
        val date = Instant.ofEpochSecond(time.toLong())
            .atZone(zone)
            .format(java.time.format.DateTimeFormatter.ofPattern("MMM d · h:mm a"))
        return "$date · ${percent(ShownValue.of(value, remaining))} ${if (remaining) "left" else "used"}"
    }
    fun inspect(x: Float, width: Float) {
        val right = 8.dp.value * density
        val plotWidth = (width - gutterPx - right).coerceAtLeast(1f)
        val fraction = ((x - gutterPx) / plotWidth).coerceIn(0f, 1f)
        val time = begin + (end - begin) * fraction
        inspectedAt = time
        onInspectionChange(inspectionLabel(time))
        tick(time)
    }
    fun endInspection() {
        inspectedAt = null
        onInspectionChange(null)
        tick(null)
    }
    // The gesture block outlives recompositions (a refresh moves Now and the data), so it
    // reads the newest callbacks through these instead of the ones it started with.
    val currentInspect by rememberUpdatedState<(Float, Float) -> Unit>({ x, w -> inspect(x, w) })
    val currentEnd by rememberUpdatedState<() -> Unit>({ endInspection() })
    Box(
        modifier.pointerInput(begin, end, gutterPx) {
            detectHorizontalDragGestures(
                onDragStart = { currentInspect(it.x, size.width.toFloat()) },
                onDragEnd = { currentEnd() },
                onDragCancel = { currentEnd() },
                onHorizontalDrag = { change, _ ->
                    change.consume()
                    currentInspect(change.position.x, size.width.toFloat())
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
                val value = valueAt(time)
                drawLine(secondary, Offset(x(time), top), Offset(x(time), y0), 1.dp.toPx())
                drawCircle(ink, 4.dp.toPx(), Offset(x(time), y(value)))
            }
            drawCircle(ink, 6.5.dp.toPx(), Offset(nowX, nowY))
            drawCircle(amber, 4.5.dp.toPx(), Offset(nowX, nowY))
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
