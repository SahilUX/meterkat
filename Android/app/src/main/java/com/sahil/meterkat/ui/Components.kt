package com.sahil.meterkat.ui

import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.draw.drawWithCache

import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import kotlin.math.cos
import kotlin.math.sin
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.WarningAmber
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.sahil.meterkat.R
import com.sahil.meterkat.model.providerNames

/** The colour for a provider's name: ink. Provider tints no longer colour text. */
@Composable
@Suppress("UNUSED_PARAMETER")
fun providerTextColor(id: String): Color = MaterialTheme.meterkat.ink

/** The vector mark for a provider id, or null for an id with no mark. */
fun providerLogoResource(id: String): Int? =
    when (id) {
        "claude" -> R.drawable.provider_claude
        "openai" -> R.drawable.provider_openai
        "openrouter" -> R.drawable.provider_openrouter
        "copilot" -> R.drawable.provider_copilot
        "gemini" -> R.drawable.provider_gemini
        "cursor" -> R.drawable.provider_cursor
        "opencode" -> R.drawable.provider_opencode
        "zai" -> R.drawable.provider_zai
        "kimi" -> R.drawable.provider_kimi
        "minimax" -> R.drawable.provider_minimax
        "bailian" -> R.drawable.provider_bailian
        "deepseek" -> R.drawable.provider_deepseek
        "tokenharbor" -> R.drawable.provider_tokenharbor
        "antigravity" -> R.drawable.provider_antigravity
        else -> null
    }

/** Brand-coloured logo with no background. An explicit tint overrides branding on amber. */
@Composable
fun ProviderGlyph(id: String, size: Int, tint: Color = Color.Unspecified) {
    val logo = providerLogoResource(id)
    val brand = providerColor(id, MaterialTheme.meterkat.dark)
    val resolved = if (tint == Color.Unspecified) brand else tint
    val gradientColors = providerLogoColors(id, MaterialTheme.meterkat.dark)
    if (logo != null) {
        if (id == "gemini" && tint == Color.Unspecified) {
            // Google's blue/red gradient, masked to the vector silhouette.
            androidx.compose.foundation.Image(painterResource(logo), null,
                Modifier.size(size.dp).graphicsLayer { compositingStrategy = androidx.compose.ui.graphics.CompositingStrategy.Offscreen }
                    .drawWithCache {
                        val brush = androidx.compose.ui.graphics.Brush.linearGradient(gradientColors)
                        onDrawWithContent { drawContent(); drawRect(brush, blendMode = androidx.compose.ui.graphics.BlendMode.SrcIn) }
                    })
        } else Icon(painterResource(logo), null, Modifier.size(size.dp), tint = resolved)
    }
    else
        Box(Modifier.size(size.dp), contentAlignment = Alignment.Center) {
            Text(
                (providerNames[id] ?: id).take(1),
                color = resolved,
                fontWeight = FontWeight.Bold,
            )
        }
}

/** A provider logo in ink, with no background. */
@Composable
internal fun ProviderMark(id: String, size: Int = 36) {
    Box(Modifier.size(size.dp), contentAlignment = Alignment.Center) {
        ProviderGlyph(id, (size * .6f).toInt())
    }
}

/**
 * A message. A warning is an amber block with ink text (12dp corner, no stripe); a plain note is
 * ink text with an icon and no box. [onCard] is kept for old call sites and does nothing.
 */
@Composable
@Suppress("UNUSED_PARAMETER")
fun Notice(text: String, warning: Boolean = false, onCard: Boolean = false, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.meterkat
    if (warning)
        Row(
            modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(colors.amber).padding(16.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Icon(Icons.Default.WarningAmber, null, Modifier.size(20.dp), tint = colors.onAmber)
            Text(text, style = MaterialTheme.typography.bodyMedium, color = colors.onAmber)
        }
    else
        Row(modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Icon(Icons.Default.Info, null, Modifier.size(20.dp), tint = colors.ink)
            Text(text, style = MaterialTheme.typography.bodyMedium, color = colors.ink)
        }
}

/**
 * The one primary button of a screen: an ink fill with ground-coloured text on one line, full
 * width. Pin it to the bottom of the screen or sheet.
 */
@Composable
fun PrimaryButton(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true) {
    val colors = MaterialTheme.meterkat
    Button(
        onClick,
        modifier.fillMaxWidth().heightIn(min = 52.dp),
        enabled = enabled,
        shape = CircleShape,
        colors =
            ButtonDefaults.buttonColors(
                containerColor = colors.ink,
                contentColor = colors.ground,
                disabledContainerColor = colors.ink.copy(alpha = .12f),
                disabledContentColor = colors.inkSecondary,
            ),
    ) {
        Text(text, style = MaterialTheme.typography.labelLarge, maxLines = 1)
    }
}

/** A secondary action: plain `label` text in ink, with no outline. */
@Composable
fun PlainAction(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    underline: Boolean = false,
    color: Color = MaterialTheme.meterkat.ink,
) {
    TextButton(
        onClick,
        modifier.heightIn(min = 48.dp),
        enabled = enabled,
        colors = ButtonDefaults.textButtonColors(contentColor = color, disabledContentColor = MaterialTheme.meterkat.inkSecondary),
    ) {
        Text(
            text,
            style = MaterialTheme.typography.labelLarge,
            textDecoration = if (underline) TextDecoration.Underline else null,
        )
    }
}

/** A section heading in `section` style, in normal case. */
@Composable
fun SectionTitle(text: String, modifier: Modifier = Modifier) {
    Text(
        text,
        modifier.semantics { heading() },
        style = MaterialTheme.typography.titleLarge,
        color = MaterialTheme.meterkat.ink,
    )
}

/** Secondary text, in `meta`. */
@Composable
fun MetaText(text: String, modifier: Modifier = Modifier, color: Color = MaterialTheme.meterkat.inkSecondary) {
    Text(text, modifier, style = MaterialTheme.typography.bodySmall, color = color)
}

/**
 * A switch between a few values (Used and Remaining, or the API cost range). The chosen one is an
 * ink fill with ground text; the others are plain ink text. No outline and no grey track.
 */
@Composable
fun <T> Segmented(
    options: List<Pair<T, String>>,
    selected: T,
    onSelect: (T) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MaterialTheme.meterkat
    Row(modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(colors.surface).padding(4.dp).selectableGroup(), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        options.forEach { (value, label) ->
            val chosen = value == selected
            Box(
                Modifier.weight(1f)
                    .heightIn(min = 48.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(if (chosen) colors.ink else Color.Transparent)
                    .selectable(chosen, onClick = { onSelect(value) }, role = Role.RadioButton),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    label,
                    Modifier.padding(horizontal = 4.dp),
                    style = MaterialTheme.typography.labelLarge,
                    color = if (chosen) colors.ground else colors.ink,
                    maxLines = 1,
                    textAlign = TextAlign.Center,
                )
            }
        }
    }
}

/**
 * The approved icon's gauge on the 88-unit grid of `Icon/meterkat.svg`: an arc, a needle and a
 * hub. Ink arc and hub with an amber needle; on an amber tile all three are [OnAmber].
 *
 * @param value where the needle points: 0 is the left end of the arc, 1 the right.
 */
@Composable
fun GaugeMark(
    modifier: Modifier = Modifier,
    ink: Color = MaterialTheme.meterkat.ink,
    needle: Color = MaterialTheme.meterkat.amber,
    value: Float = 0.62f,
) {
    Canvas(modifier.aspectRatio(1f).clearAndSetSemantics {}) {
        val unit = size.minDimension / 88f
        val hub = Offset(44f * unit, 54f * unit)
        val radius = 24f * unit
        drawArc(
            ink,
            startAngle = 180f,
            sweepAngle = 180f,
            useCenter = false,
            topLeft = Offset(hub.x - radius, hub.y - radius),
            size = Size(radius * 2, radius * 2),
            style = Stroke(6.5f * unit, cap = StrokeCap.Round),
        )
        val angle = Math.PI * (1 - value.coerceIn(0f, 1f))
        val tip = Offset(hub.x + (cos(angle) * 22f * unit).toFloat(), hub.y - (sin(angle) * 22f * unit).toFloat())
        drawLine(needle, hub, tip, 5f * unit, StrokeCap.Round)
        drawCircle(ink, 5.5f * unit, hub)
    }
}

/** A labelled field on the standard filled surface. */
@Composable
fun MeterkatTextField(
    value: String,
    onChange: (String) -> Unit,
    label: String,
    modifier: Modifier = Modifier,
    isError: Boolean = false,
    enabled: Boolean = true,
    singleLine: Boolean = false,
    maxLines: Int = if (singleLine) 1 else 4,
) {
    val colors = MaterialTheme.meterkat
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(label, style = MaterialTheme.typography.labelMedium, color = colors.ink)
        TextField(
            value, onChange, Modifier.fillMaxWidth().semantics { contentDescription = label }.heightIn(min = if (singleLine) 48.dp else 92.dp),
            enabled = enabled, isError = isError, singleLine = singleLine, maxLines = maxLines,
            shape = RoundedCornerShape(12.dp),
            colors = TextFieldDefaults.colors(
                focusedContainerColor = colors.surface,
                unfocusedContainerColor = colors.surface,
                disabledContainerColor = colors.surface.copy(alpha = .4f),
                errorContainerColor = if (colors.dark) Color(0xFF4A1521) else Color(0xFFFDE2E7),
                focusedIndicatorColor = Color.Transparent,
                unfocusedIndicatorColor = Color.Transparent,
                disabledIndicatorColor = Color.Transparent,
                errorIndicatorColor = Color.Transparent,
                focusedTextColor = colors.ink, unfocusedTextColor = colors.ink,
                cursorColor = colors.ink, errorCursorColor = colors.danger,
            ),
        )
    }
}

/** A standard confirmation with stacked actions and a raised surface. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MeterkatDialog(
    title: String,
    onDismiss: () -> Unit,
    confirmLabel: String,
    onConfirm: () -> Unit,
    confirmEnabled: Boolean = true,
    dismissLabel: String = "Cancel",
    destructive: Boolean = false,
    text: @Composable () -> Unit,
) {
    val colors = MaterialTheme.meterkat
    BasicAlertDialog(onDismissRequest = onDismiss) {
        Surface(
            modifier = Modifier.widthIn(max = 340.dp),
            shape = RoundedCornerShape(24.dp),
            color = if (colors.dark) Color(0xFF1E1E1E) else Color.White,
            contentColor = colors.ink,
        ) {
            Column(Modifier.verticalScroll(rememberScrollState()).padding(24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Text(title, style = MaterialTheme.typography.headlineMedium)
                CompositionLocalProvider(LocalContentColor provides colors.inkSecondary) { text() }
                Button(
                    onClick = onConfirm, enabled = confirmEnabled,
                    modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp),
                    shape = RoundedCornerShape(26.dp),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = if (destructive) colors.danger else colors.ink,
                        contentColor = if (destructive) colors.onDanger else colors.ground,
                    ),
                ) { Text(confirmLabel, maxLines = 1) }
                PlainAction(dismissLabel, onDismiss, modifier = Modifier.align(Alignment.CenterHorizontally))
            }
        }
    }
}

/** A Material switch: an amber track with an ink thumb when on. */
@Composable
fun MeterkatSwitch(checked: Boolean, onChange: ((Boolean) -> Unit)?, modifier: Modifier = Modifier) {
    Switch(
        checked,
        onChange,
        modifier,
        colors =
            SwitchDefaults.colors(
                checkedTrackColor = MaterialTheme.meterkat.amber,
                checkedBorderColor = MaterialTheme.meterkat.amber,
                checkedThumbColor = MaterialTheme.meterkat.onAmber,
                uncheckedTrackColor = MaterialTheme.meterkat.surface,
                uncheckedBorderColor = Color.Transparent,
                uncheckedThumbColor = MaterialTheme.meterkat.ink,
            ),
    )
}

/** The small orange dot that marks a provider with a problem. */
@Composable
fun ProblemDot(ring: Color, modifier: Modifier = Modifier) {
    Box(
        modifier
            .size(13.dp)
            .background(ring, CircleShape)
            .padding(2.dp)
            .background(MaterialTheme.meterkat.amber, CircleShape)
    )
}

/** Pen placed beside the name it edits. */
@Composable
fun EditIconButton(label: String, onClick: () -> Unit) {
    IconButton(onClick) {
        Icon(androidx.compose.material.icons.Icons.Default.Edit, label, tint = MaterialTheme.meterkat.ink)
    }
}

/** A destructive action always names its target and confirms before calling the action. */
@Composable
fun DestructiveAction(label: String, target: String, message: String, enabled: Boolean = true, action: () -> Unit) {
    var asking by remember { mutableStateOf(false) }
    val colors = MaterialTheme.meterkat
    Button(
        onClick = { asking = true }, enabled = enabled,
        modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp),
        colors = ButtonDefaults.buttonColors(containerColor = colors.danger, contentColor = colors.onDanger),
    ) {
        Icon(androidx.compose.material.icons.Icons.Default.Delete, null)
        Spacer(Modifier.width(8.dp))
        Text(label, style = MaterialTheme.typography.labelLarge)
    }
    if (asking) MeterkatDialog(
        title = "$label $target?", onDismiss = { asking = false }, confirmLabel = label,
        onConfirm = { asking = false; action() }, destructive = true,
    ) { Text(message) }
}
