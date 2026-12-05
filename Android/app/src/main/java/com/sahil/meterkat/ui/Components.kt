package com.sahil.meterkat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.WarningAmber
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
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

/** A provider's logo (or its first letter) in one colour, with no background. */
@Composable
fun ProviderGlyph(id: String, size: Int, tint: Color = MaterialTheme.meterkat.ink) {
    val logo = providerLogoResource(id)
    if (logo != null) Icon(painterResource(logo), null, Modifier.size(size.dp), tint = tint)
    else
        Box(Modifier.size(size.dp), contentAlignment = Alignment.Center) {
            Text(
                (providerNames[id] ?: id).take(1),
                color = tint,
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
 * A message. A warning is an orange block; a plain note is a grey one. [onCard] is for a notice
 * inside a white card, where it takes the page colour so it still stands out.
 */
@Composable
fun Notice(text: String, warning: Boolean = false, onCard: Boolean = false) {
    val colors = MaterialTheme.meterkat
    Surface(
        shape = RoundedCornerShape(12.dp),
        color = if (warning) colors.amber else MaterialTheme.colorScheme.background,
        contentColor = if (warning) colors.onAmber else colors.ink,
    ) {
        Row(
            Modifier.padding(16.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Icon(
                if (warning) Icons.Default.WarningAmber else Icons.Default.Info,
                null,
                Modifier.size(20.dp),
                tint = if (warning) colors.onAmber else colors.inkSecondary,
            )
            Text(text, style = MaterialTheme.typography.bodyMedium)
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
                uncheckedTrackColor = MaterialTheme.meterkat.ground,
                uncheckedBorderColor = MaterialTheme.meterkat.inkSecondary,
                uncheckedThumbColor = MaterialTheme.meterkat.inkSecondary,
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
