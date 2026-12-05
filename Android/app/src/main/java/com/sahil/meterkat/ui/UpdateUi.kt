package com.sahil.meterkat.ui

import android.text.format.Formatter
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.SystemUpdate
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.sahil.meterkat.domain.AvailableUpdate
import com.sahil.meterkat.domain.ReleaseNotes
import com.sahil.meterkat.domain.UpdateCopy
import com.sahil.meterkat.update.UpdatePhase

/** The line at the top of Usage when a newer version is out. A tap opens the update sheet. */
@Composable
fun UpdateBanner(@Suppress("UNUSED_PARAMETER") update: AvailableUpdate, phase: UpdatePhase, onClick: () -> Unit) {
    val colors = MaterialTheme.meterkat
    Row(
        Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button, onClick = onClick),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(Icons.Default.SystemUpdate, null, Modifier.size(20.dp), tint = colors.ink)
        Column(Modifier.weight(1f)) {
            Text(UpdateCopy.TITLE, style = MaterialTheme.typography.labelLarge, color = colors.ink)
            MetaText(phaseLine(phase) ?: "Tap to see what's new")
        }
        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, Modifier.size(20.dp), tint = colors.ink)
    }
}

private fun phaseLine(phase: UpdatePhase): String? =
    when (phase) {
        UpdatePhase.Idle -> null
        is UpdatePhase.Downloading -> "Downloading" + (phase.fraction?.let { " ${(it * 100).toInt()}%" } ?: "…")
        UpdatePhase.Verifying -> "Checking the download…"
        UpdatePhase.Installing -> "Waiting for the installer…"
        is UpdatePhase.Failed -> phase.message
    }

/**
 * The update sheet, in the same plain words as the Mac: one message, what's new, one Update
 * button and progress. Call it inside a `ModalBottomSheet`.
 */
@Composable
fun ColumnScope.UpdateSheet(
    update: AvailableUpdate,
    @Suppress("UNUSED_PARAMETER") installed: String,
    phase: UpdatePhase,
    onUpdate: () -> Unit,
    onCancel: () -> Unit,
    onLater: () -> Unit,
) {
    val context = LocalContext.current
    val colors = MaterialTheme.meterkat
    val lines = remember(update.notes) { UpdateCopy.whatsNew(ReleaseNotes.parse(update.notes)) }
    val summary = UpdateCopy.summary(lines)
    val busy = phase is UpdatePhase.Downloading || phase == UpdatePhase.Verifying || phase == UpdatePhase.Installing
    SheetFrame(
        footer = {
            PrimaryButton(if (phase is UpdatePhase.Failed) UpdateCopy.RETRY else UpdateCopy.ACTION, onUpdate, enabled = !busy)
            PlainAction(
                if (phase is UpdatePhase.Downloading) "Cancel" else "Later",
                if (phase is UpdatePhase.Downloading) onCancel else onLater,
                enabled = phase !is UpdatePhase.Verifying && phase !is UpdatePhase.Installing,
            )
            MetaText(
                "Downloads from GitHub. Android asks you to confirm the install.",
                Modifier.fillMaxWidth(),
            )
        }
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                UpdateCopy.TITLE,
                Modifier.semantics { heading() },
                style = MaterialTheme.typography.headlineLarge,
                color = colors.ink,
            )
            MetaText(UpdateCopy.detail(update.version, update.apkSize.takeIf { it > 0 }?.let { Formatter.formatShortFileSize(context, it) }))
        }
        if (summary != null) Text(summary, style = MaterialTheme.typography.bodyLarge, color = colors.ink)
        else if (lines.isNotEmpty())
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                SectionTitle("What's new")
                lines.forEach {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text("•", style = MaterialTheme.typography.bodyLarge, color = colors.ink)
                        Text(it, style = MaterialTheme.typography.bodyLarge, color = colors.ink)
                    }
                }
            }
        when (phase) {
            is UpdatePhase.Downloading ->
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    val fraction = phase.fraction
                    if (fraction == null) LinearProgressIndicator(Modifier.fillMaxWidth(), color = colors.ink, trackColor = colors.inkFaint)
                    else LinearProgressIndicator({ fraction }, Modifier.fillMaxWidth(), color = colors.ink, trackColor = colors.inkFaint)
                    MetaText(phaseLine(phase).orEmpty())
                }
            UpdatePhase.Verifying, UpdatePhase.Installing ->
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    LinearProgressIndicator(Modifier.fillMaxWidth(), color = colors.ink, trackColor = colors.inkFaint)
                    MetaText(phaseLine(phase).orEmpty())
                }
            is UpdatePhase.Failed -> Notice(phase.message, warning = true)
            UpdatePhase.Idle -> {}
        }
    }
}
