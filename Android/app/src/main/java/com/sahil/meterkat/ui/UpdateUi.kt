package com.sahil.meterkat.ui

import android.text.format.Formatter
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.SystemUpdate
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.sahil.meterkat.domain.AvailableUpdate
import com.sahil.meterkat.domain.NoteBlock
import com.sahil.meterkat.domain.ReleaseNotes
import com.sahil.meterkat.update.UpdatePhase

/** The small card at the top of Usage when a newer version is out. */
@Composable
fun UpdateBanner(update: AvailableUpdate, phase: UpdatePhase, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .background(MaterialTheme.colorScheme.primaryContainer)
            .clickable(onClick = onClick)
            .padding(start = 14.dp, end = 10.dp, top = 12.dp, bottom = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(Icons.Default.SystemUpdate, null, Modifier.size(20.dp), tint = MaterialTheme.meterkat.accentText)
        Column(Modifier.weight(1f)) {
            Text(
                "Meterkat ${update.version} is available",
                style = MaterialTheme.typography.bodyMedium,
                fontWeight = FontWeight.SemiBold,
            )
            Text(
                phaseLine(phase) ?: "See what's new",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        Icon(Icons.Default.ChevronRight, null, Modifier.size(20.dp), tint = MaterialTheme.meterkat.faint)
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

/** The update sheet: what's new, then Update and Later. */
@Composable
fun UpdateSheet(
    update: AvailableUpdate,
    installed: String,
    phase: UpdatePhase,
    onUpdate: () -> Unit,
    onCancel: () -> Unit,
    onLater: () -> Unit,
) {
    val context = LocalContext.current
    val notes = remember(update.notes) { ReleaseNotes.parse(update.notes) }
    val busy = phase is UpdatePhase.Downloading || phase == UpdatePhase.Verifying || phase == UpdatePhase.Installing
    Column(
        Modifier.padding(horizontal = 20.dp).padding(bottom = 16.dp).navigationBarsPadding(),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Column {
            Text(
                "Meterkat ${update.version}",
                style = MaterialTheme.typography.headlineSmall,
                fontWeight = FontWeight.Bold,
            )
            Text(
                listOfNotNull(
                        "You have $installed",
                        update.apkSize.takeIf { it > 0 }?.let { Formatter.formatShortFileSize(context, it) },
                    )
                    .joinToString(" · "),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        Card(
            Modifier.weight(1f, fill = false),
            shape = RoundedCornerShape(20.dp),
            colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
        ) {
            Column(
                Modifier.verticalScroll(rememberScrollState()).padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    "What's new",
                    style = MaterialTheme.typography.labelLarge,
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.meterkat.accentText,
                )
                if (notes.isEmpty())
                    Text("No release notes.", style = MaterialTheme.typography.bodyMedium)
                notes.forEach { NoteLine(it) }
            }
        }
        when (phase) {
            is UpdatePhase.Downloading ->
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    val fraction = phase.fraction
                    if (fraction == null) LinearProgressIndicator(Modifier.fillMaxWidth(), color = MaterialTheme.meterkat.ink)
                    else LinearProgressIndicator({ fraction }, Modifier.fillMaxWidth(), color = MaterialTheme.meterkat.ink)
                    Text(
                        phaseLine(phase).orEmpty(),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            UpdatePhase.Verifying, UpdatePhase.Installing ->
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    LinearProgressIndicator(Modifier.fillMaxWidth(), color = MaterialTheme.meterkat.ink)
                    Text(
                        phaseLine(phase).orEmpty(),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            is UpdatePhase.Failed -> Notice(phase.message, warning = true)
            UpdatePhase.Idle -> {}
        }
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Button(
                onClick = onUpdate,
                enabled = !busy,
                modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
                colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.meterkat.ink, contentColor = MaterialTheme.meterkat.ground),
            ) {
                Text(if (phase is UpdatePhase.Failed) "Try again" else "Update", fontWeight = FontWeight.SemiBold)
            }
            TextButton(
                onClick = if (phase is UpdatePhase.Downloading) onCancel else onLater,
                enabled = phase !is UpdatePhase.Verifying && phase !is UpdatePhase.Installing,
                modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
            ) {
                Text(
                    if (phase is UpdatePhase.Downloading) "Cancel" else "Later",
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.meterkat.accentText,
                )
            }
            Text(
                "Downloads from GitHub. Android asks you to confirm the install.",
                Modifier.fillMaxWidth().padding(top = 4.dp),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = androidx.compose.ui.text.style.TextAlign.Center,
            )
        }
    }
}

@Composable
private fun NoteLine(block: NoteBlock) {
    when (block) {
        is NoteBlock.Heading ->
            Text(
                block.text,
                Modifier.padding(top = 4.dp),
                style = MaterialTheme.typography.bodyLarge,
                fontWeight = FontWeight.SemiBold,
            )
        is NoteBlock.Bullet ->
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("•", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(block.text, style = MaterialTheme.typography.bodyMedium)
            }
        is NoteBlock.Paragraph -> Text(block.text, style = MaterialTheme.typography.bodyMedium)
    }
}
