package com.sahil.meterkat.ui

import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.draw.drawWithCache

import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.tween
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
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
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.sahil.meterkat.R
import com.sahil.meterkat.model.providerNames
import kotlinx.coroutines.launch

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
 * ink text with an icon and no box.
 */
@Composable
fun Notice(text: String, warning: Boolean = false, modifier: Modifier = Modifier) {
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
    val interactionSource = remember { MutableInteractionSource() }
    val stateModifier = actionStateModifier(enabled, interactionSource, 26.dp)
    Button(
        onClick,
        modifier.fillMaxWidth().heightIn(min = 52.dp).then(stateModifier),
        enabled = enabled,
        interactionSource = interactionSource,
        shape = CircleShape,
        colors =
            ButtonDefaults.buttonColors(
                containerColor = colors.ink,
                contentColor = colors.ground,
                disabledContainerColor = colors.ink,
                disabledContentColor = colors.ground,
            ),
    ) {
        Text(text, style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Bold), maxLines = 1)
    }
}

/** A secondary action: plain `label` text in ink, with no outline. */
@Composable
fun PlainAction(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    color: Color = MaterialTheme.meterkat.ink,
    /** Underlined when the action sits inline in body text, so it reads as tappable. */
    underline: Boolean = false,
) {
    val interactionSource = remember { MutableInteractionSource() }
    val stateModifier = actionStateModifier(enabled, interactionSource, 22.dp, pressedAlpha = .6f, pressedScale = 1f)
    TextButton(
        onClick,
        modifier.heightIn(min = 44.dp).then(stateModifier),
        enabled = enabled,
        interactionSource = interactionSource,
        colors = ButtonDefaults.textButtonColors(contentColor = color, disabledContentColor = color),
    ) {
        Text(
            text,
            style = MaterialTheme.typography.labelLarge.copy(
                fontWeight = FontWeight.SemiBold,
                textDecoration = if (underline) TextDecoration.Underline else null,
            ),
        )
    }
}

@Composable
private fun actionStateModifier(
    enabled: Boolean,
    interactionSource: MutableInteractionSource,
    radius: Dp,
    pressedAlpha: Float = .85f,
    pressedScale: Float = .98f,
): Modifier {
    val pressed by interactionSource.collectIsPressedAsState()
    var focused by remember { mutableStateOf(false) }
    val colors = MaterialTheme.meterkat
    return Modifier
        .graphicsLayer {
            val scale = if (pressed && enabled) pressedScale else 1f
            scaleX = scale
            scaleY = scale
            alpha = if (!enabled) .4f else if (pressed) pressedAlpha else 1f
        }
        .onFocusChanged { focused = it.isFocused }
        .drawWithContent {
            drawContent()
            if (focused && enabled) {
                val inset = 2.dp.toPx()
                val stroke = 3.dp.toPx()
                drawRoundRect(
                    color = colors.focus,
                    topLeft = Offset(-inset, -inset),
                    size = Size(size.width + inset * 2, size.height + inset * 2),
                    cornerRadius = CornerRadius(radius.toPx() + inset),
                    style = Stroke(stroke),
                )
            }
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

/** A roomy, unboxed row with a pressed fill and optional supporting text. */
@Composable
fun BrandListRow(
    title: String,
    detail: String? = null,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    onClick: (() -> Unit)? = null,
    leading: @Composable (() -> Unit)? = null,
    trailing: @Composable (() -> Unit)? = null,
) {
    val colors = MaterialTheme.meterkat
    val interactionSource = remember { MutableInteractionSource() }
    val pressed by interactionSource.collectIsPressedAsState()
    var focused by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(14.dp)
    Row(
        modifier.fillMaxWidth()
            .heightIn(min = 72.dp)
            .drawBehind {
                if (pressed && enabled) {
                    val inset = 8.dp.toPx()
                    drawRoundRect(
                        color = colors.surface,
                        topLeft = Offset(inset, 0f),
                        size = Size(size.width - inset * 2, size.height),
                        cornerRadius = CornerRadius(14.dp.toPx()),
                    )
                }
            }
            .then(
                if (onClick != null) {
                    Modifier.graphicsLayer { alpha = if (enabled) 1f else .4f }
                        .onFocusChanged { focused = it.isFocused }
                        .drawWithContent {
                            drawContent()
                            if (focused && enabled) {
                                val inset = 2.dp.toPx()
                                drawRoundRect(
                                    color = colors.focus,
                                    topLeft = Offset(-inset, -inset),
                                    size = Size(size.width + inset * 2, size.height + inset * 2),
                                    cornerRadius = CornerRadius(16.dp.toPx()),
                                    style = Stroke(3.dp.toPx()),
                                )
                            }
                        }
                        .clickable(
                            enabled = enabled,
                            interactionSource = interactionSource,
                            indication = null,
                            role = Role.Button,
                            onClick = onClick,
                        )
                } else Modifier
            )
            .padding(vertical = 12.dp)
            .semantics(mergeDescendants = true) {},
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        leading?.invoke()
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                title,
                style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Bold),
                color = colors.ink,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            detail?.let {
                Text(
                    it,
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.inkSecondary,
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        trailing?.invoke()
    }
}

/** A raised bottom sheet with the shared grabber, scrim, and animated close action. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BrandSheet(
    onDismiss: () -> Unit,
    dismissible: Boolean = true,
    content: @Composable ColumnScope.(close: () -> Unit) -> Unit,
) {
    val colors = MaterialTheme.meterkat
    val canDismiss by rememberUpdatedState(dismissible)
    val sheetState =
        rememberModalBottomSheetState(
            skipPartiallyExpanded = true,
            confirmValueChange = remember { { it != SheetValue.Hidden || canDismiss } },
        )
    val scope = rememberCoroutineScope()
    ModalBottomSheet(
        // Back hides the sheet without asking confirmValueChange first.
        onDismissRequest = { if (canDismiss) onDismiss() else scope.launch { sheetState.show() } },
        sheetState = sheetState,
        containerColor = colors.raised,
        contentColor = colors.ink,
        scrimColor = Color.Black.copy(alpha = if (colors.dark) .6f else .5f),
        dragHandle = {
            Box(
                Modifier.padding(top = 8.dp)
                    .size(width = 36.dp, height = 5.dp)
                    .clip(CircleShape)
                    .background(colors.inkSecondary.copy(alpha = .4f)),
            )
        },
        shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp),
    ) {
        content {
            scope.launch { sheetState.hide() }.invokeOnCompletion { onDismiss() }
        }
    }
}

/** A whole-row switch with a 48dp touch target, pressed fill, and the shared focus ring. */
@Composable
fun BrandSwitchRow(
    title: String,
    detail: String? = null,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    leading: @Composable (() -> Unit)? = null,
) {
    val colors = MaterialTheme.meterkat
    val view = LocalView.current
    val interactionSource = remember { MutableInteractionSource() }
    val pressed by interactionSource.collectIsPressedAsState()
    var focused by remember { mutableStateOf(false) }
    Row(
        modifier.fillMaxWidth()
            .heightIn(min = 56.dp)
            .drawBehind {
                if (pressed && enabled) {
                    val inset = 8.dp.toPx()
                    drawRoundRect(
                        color = colors.surface,
                        topLeft = Offset(inset, 0f),
                        size = Size(size.width - inset * 2, size.height),
                        cornerRadius = CornerRadius(14.dp.toPx()),
                    )
                }
            }
            .onFocusChanged { focused = it.isFocused }
            .drawWithContent {
                drawContent()
                if (focused && enabled) {
                    val inset = 2.dp.toPx()
                    drawRoundRect(
                        color = colors.focus,
                        topLeft = Offset(-inset, -inset),
                        size = Size(size.width + inset * 2, size.height + inset * 2),
                        cornerRadius = CornerRadius(16.dp.toPx()),
                        style = Stroke(3.dp.toPx()),
                    )
                }
            }
            .toggleable(
                value = checked,
                enabled = enabled,
                interactionSource = interactionSource,
                indication = null,
                role = Role.Switch,
                onValueChange = {
                    Haptics.play(view, if (it) Haptics.Event.TOGGLE_ON else Haptics.Event.TOGGLE_OFF)
                    onCheckedChange(it)
                },
            )
            .padding(vertical = 8.dp)
            .semantics(mergeDescendants = true) {},
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        leading?.invoke()
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                title,
                style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Bold),
                color = colors.ink,
            )
            detail?.let { MetaText(it) }
        }
        MeterkatSwitch(checked, null, enabled = enabled)
    }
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
    enabled: Boolean = true,
) {
    val colors = MaterialTheme.meterkat
    val selectedIndex = options.indexOfFirst { it.first == selected }.coerceAtLeast(0)
    BoxWithConstraints(
        modifier.fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(colors.surface)
            .padding(4.dp)
            .selectableGroup(),
    ) {
        if (options.isNotEmpty()) {
            val segmentWidth = maxWidth / options.size
            val indicatorX by animateDpAsState(
                segmentWidth * selectedIndex,
                animationSpec = tween(200),
                label = "segment-indicator",
            )
            Box(
                Modifier.offset(x = indicatorX)
                    .width(segmentWidth)
                    .height(44.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.ink),
            )
            Row {
                options.forEach { (value, label) ->
                    val chosen = value == selected
                    val interactionSource = remember(value) { MutableInteractionSource() }
                    val pressed by interactionSource.collectIsPressedAsState()
                    var focused by remember(value) { mutableStateOf(false) }
                    Box(
                        Modifier.weight(1f)
                            .heightIn(min = 44.dp)
                            .graphicsLayer { alpha = if (!enabled) .4f else if (pressed) .6f else 1f }
                            .onFocusChanged { focused = it.isFocused }
                            .drawWithContent {
                                drawContent()
                                if (focused && enabled) {
                                    val inset = 2.dp.toPx()
                                    drawRoundRect(
                                        color = colors.focus,
                                        topLeft = Offset(-inset, -inset),
                                        size = Size(size.width + inset * 2, size.height + inset * 2),
                                        cornerRadius = CornerRadius(12.dp.toPx()),
                                        style = Stroke(3.dp.toPx()),
                                    )
                                }
                            }
                            .selectable(
                                selected = chosen,
                                enabled = enabled,
                                interactionSource = interactionSource,
                                indication = null,
                                onClick = { onSelect(value) },
                                role = Role.RadioButton,
                            ),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            label,
                            Modifier.padding(horizontal = 4.dp),
                            style = MaterialTheme.typography.labelLarge.copy(fontSize = 16.sp, fontWeight = FontWeight.SemiBold),
                            color = if (chosen) colors.ground else colors.ink,
                            maxLines = 1,
                            textAlign = TextAlign.Center,
                        )
                    }
                }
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
    helperText: String? = null,
    errorMessage: String? = null,
    placeholder: String? = null,
    readOnly: Boolean = false,
) {
    val colors = MaterialTheme.meterkat
    var focused by remember { mutableStateOf(false) }
    Column(
        modifier.fillMaxWidth().graphicsLayer { alpha = if (enabled) 1f else .4f },
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Text(
            label,
            style = MaterialTheme.typography.labelMedium.copy(fontSize = 13.sp, lineHeight = 16.sp, fontWeight = FontWeight.SemiBold),
            color = colors.ink,
        )
        TextField(
            value,
            onChange,
            Modifier.fillMaxWidth()
                .semantics { contentDescription = label }
                .heightIn(min = if (singleLine) 48.dp else 92.dp)
                .onFocusChanged { focused = it.isFocused }
                .drawWithContent {
                    drawContent()
                    if (focused) {
                        val inset = 2.dp.toPx()
                        drawRoundRect(
                            color = colors.focus,
                            topLeft = Offset(-inset, -inset),
                            size = Size(size.width + inset * 2, size.height + inset * 2),
                            cornerRadius = CornerRadius(14.dp.toPx()),
                            style = Stroke(3.dp.toPx()),
                        )
                    }
                },
            enabled = enabled, isError = isError, singleLine = singleLine, maxLines = maxLines,
            readOnly = readOnly,
            placeholder = placeholder?.let { hint -> { Text(hint, color = colors.inkSecondary) } },
            shape = RoundedCornerShape(12.dp),
            colors = TextFieldDefaults.colors(
                focusedContainerColor = if (readOnly) colors.ground else colors.surface,
                unfocusedContainerColor = if (readOnly) colors.ground else colors.surface,
                disabledContainerColor = colors.surface,
                errorContainerColor = colors.dangerTint,
                focusedIndicatorColor = Color.Transparent,
                unfocusedIndicatorColor = Color.Transparent,
                disabledIndicatorColor = Color.Transparent,
                errorIndicatorColor = Color.Transparent,
                focusedTextColor = colors.ink, unfocusedTextColor = colors.ink,
                disabledTextColor = colors.ink,
                cursorColor = colors.ink, errorCursorColor = colors.danger,
            ),
        )
        (errorMessage?.takeIf { isError }?.let { it to colors.danger } ?: helperText?.let { it to colors.inkSecondary })
            ?.let { (message, color) ->
                Text(message, style = MaterialTheme.typography.bodySmall, color = color)
            }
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
            color = colors.raised,
            contentColor = colors.ink,
        ) {
            Column(Modifier.verticalScroll(rememberScrollState()).padding(24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Text(title, style = MaterialTheme.typography.headlineMedium)
                CompositionLocalProvider(LocalContentColor provides colors.inkSecondary) { text() }
                val interactionSource = remember { MutableInteractionSource() }
                Button(
                    onClick = onConfirm, enabled = confirmEnabled,
                    modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp)
                        .then(actionStateModifier(confirmEnabled, interactionSource, 26.dp)),
                    interactionSource = interactionSource,
                    shape = CircleShape,
                    colors = ButtonDefaults.buttonColors(
                        containerColor = if (destructive) colors.danger else colors.ink,
                        contentColor = if (destructive) colors.onDanger else colors.ground,
                        disabledContainerColor = if (destructive) colors.danger else colors.ink,
                        disabledContentColor = if (destructive) colors.onDanger else colors.ground,
                    ),
                ) {
                    Text(
                        confirmLabel,
                        style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Bold),
                        maxLines = 1,
                    )
                }
                PlainAction(dismissLabel, onDismiss, modifier = Modifier.align(Alignment.CenterHorizontally))
            }
        }
    }
}

/** A 52 by 32 switch track with a 24dp thumb and 220ms movement. */
@Composable
fun MeterkatSwitch(
    checked: Boolean,
    onChange: ((Boolean) -> Unit)?,
    modifier: Modifier = Modifier,
    enabled: Boolean = onChange != null,
) {
    val colors = MaterialTheme.meterkat
    val thumbX by animateDpAsState(if (checked) 24.dp else 4.dp, animationSpec = tween(220), label = "switch-thumb")
    val interactionSource = remember { MutableInteractionSource() }
    var focused by remember { mutableStateOf(false) }
    val inputModifier =
        if (onChange != null) {
            Modifier.toggleable(
                value = checked,
                enabled = enabled,
                interactionSource = interactionSource,
                indication = null,
                role = Role.Switch,
                onValueChange = onChange,
            )
        } else {
            Modifier
        }
    Box(
        modifier.size(width = 52.dp, height = 48.dp)
            .graphicsLayer { alpha = if (enabled) 1f else .4f }
            .onFocusChanged { focused = it.isFocused }
            .drawWithContent {
                drawContent()
                if (focused && enabled) {
                    val inset = 2.dp.toPx()
                    drawRoundRect(
                        color = colors.focus,
                        topLeft = Offset(-inset, 6.dp.toPx() - inset),
                        size = Size(size.width + inset * 2, 36.dp.toPx() + inset * 2),
                        cornerRadius = CornerRadius(20.dp.toPx()),
                        style = Stroke(3.dp.toPx()),
                    )
                }
            }
            .then(inputModifier)
            .semantics(mergeDescendants = true) {},
        contentAlignment = Alignment.CenterStart,
    ) {
        Box(
            Modifier.align(Alignment.CenterStart)
                .size(width = 52.dp, height = 32.dp)
                .clip(CircleShape)
                .background(if (checked) colors.amber else colors.surface),
        )
        Box(
            Modifier.align(Alignment.CenterStart)
                .offset(x = thumbX)
                .size(24.dp)
                .background(if (checked) colors.onAmber else colors.ink, CircleShape),
        )
    }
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
fun DestructiveAction(
    label: String,
    target: String,
    message: String,
    enabled: Boolean = true,
    icon: ImageVector = Icons.Default.Delete,
    action: () -> Unit,
) {
    var asking by remember { mutableStateOf(false) }
    val colors = MaterialTheme.meterkat
    val interactionSource = remember { MutableInteractionSource() }
    val stateModifier = actionStateModifier(enabled, interactionSource, 26.dp)
    Button(
        onClick = { asking = true }, enabled = enabled,
        interactionSource = interactionSource,
        modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp).then(stateModifier),
        shape = CircleShape,
        colors = ButtonDefaults.buttonColors(
            containerColor = colors.danger,
            contentColor = colors.onDanger,
            disabledContainerColor = colors.danger,
            disabledContentColor = colors.onDanger,
        ),
    ) {
        Icon(icon, null)
        Spacer(Modifier.width(8.dp))
        Text(
            "$label $target",
            style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Bold),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
    val view = LocalView.current
    if (asking) MeterkatDialog(
        title = "$label $target?", onDismiss = { asking = false }, confirmLabel = label,
        onConfirm = { Haptics.play(view, Haptics.Event.WARNING); asking = false; action() }, destructive = true,
    ) { Text(message) }
}
