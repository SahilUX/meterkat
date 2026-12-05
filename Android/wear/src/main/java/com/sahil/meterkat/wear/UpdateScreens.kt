package com.sahil.meterkat.wear

import android.content.ActivityNotFoundException
import android.content.Intent
import android.provider.Settings
import android.text.format.Formatter
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.background
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.net.toUri
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.wear.compose.foundation.lazy.ScalingLazyColumn
import androidx.wear.compose.foundation.lazy.ScalingLazyListScope
import androidx.wear.compose.foundation.lazy.rememberScalingLazyListState
import androidx.wear.compose.material.*
import androidx.wear.remote.interactions.RemoteActivityHelper
import com.sahil.meterkat.domain.AvailableUpdate
import com.sahil.meterkat.domain.WEAR_UPDATE_ASSET_NAME
import com.sahil.meterkat.update.AppUpdater
import com.sahil.meterkat.update.UpdateState
import com.sahil.meterkat.wear.update.WEAR_README_URL
import com.sahil.meterkat.wear.update.WearUpdateText
import com.sahil.meterkat.wear.update.WearUpdateView
import java.util.concurrent.Executor
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** The chip at the top of the dashboard when a newer watch app is out. */
@Composable
fun UpdateChip(update: AvailableUpdate, onClick: () -> Unit) {
    Chip(
        onClick = onClick,
        label = { Text("Update", fontWeight = FontWeight.SemiBold) },
        secondaryLabel = { Text("A new version of Meterkat is ready") },
        colors = ChipDefaults.primaryChipColors(backgroundColor = Ink, contentColor = CardColor),
        modifier = Modifier.fillMaxWidth(),
    )
}

/** The end of the dashboard: the version and "Check for updates". */
fun ScalingLazyListScope.aboutItems(updates: UpdateState, note: String?, onCheck: () -> Unit) {
    item(key = "check") {
        Chip(
            onClick = onCheck,
            enabled = !updates.checking,
            label = { Text("Check for updates") },
            secondaryLabel = {
                Text(if (updates.checking) "Checking…" else note ?: "Meterkat ${BuildConfig.VERSION_NAME}")
            },
            colors = ChipDefaults.secondaryChipColors(backgroundColor = CardColor),
            modifier = Modifier.fillMaxWidth().padding(top = 6.dp),
        )
    }
}

/** Confirm, download with progress, install; or say to install from the phone. */
@Composable
fun UpdateScreen(updater: AppUpdater, updates: UpdateState, onClose: () -> Unit) {
    val context = LocalContext.current
    val update = updates.available
    var resumed by remember { mutableStateOf(false) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { resumed = true }
    LifecycleEventEffect(Lifecycle.Event.ON_PAUSE) { resumed = false }
    // Leaving the screen clears a failure, so it opens on Update next time.
    DisposableEffect(updater) { onDispose { updater.dismissFailure() } }

    // "Install unknown apps" for Meterkat. Many watches don't have this screen; then the
    // permission comes from adb (see the README) or the update comes from the phone.
    val unknownSources =
        rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) {
            val offered = updater.state.value.available
            if (offered != null && updater.canInstall()) updater.install(offered) else updater.installNotAllowed()
        }
    fun start(offered: AvailableUpdate) {
        if (updater.canInstall()) return updater.install(offered)
        try {
            unknownSources.launch(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, "package:${context.packageName}".toUri())
            )
        } catch (_: ActivityNotFoundException) {
            updater.installNotAllowed()
        }
    }
    // The system's install confirmation opens only while Meterkat is in front.
    LaunchedEffect(updates.confirmation, resumed) {
        val confirmation = updates.confirmation
        if (resumed && confirmation != null) {
            val opened =
                try {
                    context.startActivity(confirmation)
                    true
                } catch (_: ActivityNotFoundException) {
                    false
                }
            updater.confirmationShown(opened)
        }
    }

    val view = WearUpdateText.view(updates.phase)
    // Some watches accept the install but never show anything. After a while, offer the phone.
    var slow by remember { mutableStateOf(false) }
    LaunchedEffect(view, resumed) {
        slow = false
        if (view is WearUpdateView.Progress && !view.cancellable && resumed) {
            delay(45_000)
            slow = true
        }
    }
    val state = rememberScalingLazyListState()
    Scaffold(modifier = Modifier.background(CardColor), timeText = { TimeText() }, positionIndicator = { PositionIndicator(state) }) {
        ScalingLazyColumn(
            state = state,
            contentPadding = PaddingValues(horizontal = 14.dp, vertical = 28.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            if (update == null) {
                item { Text("Meterkat is up to date.", color = Ink, textAlign = TextAlign.Center) }
                item { BackChip("Done", onClose) }
                return@ScalingLazyColumn
            }
            if (view == WearUpdateView.InstallFromPhone) {
                installFromPhone(update)
                item { BackChip("Try again") { start(update) } }
                return@ScalingLazyColumn
            }
            item {
                Text(
                    "A new version of Meterkat is ready",
                    fontSize = 24.sp,
                    fontWeight = FontWeight.Bold,
                    color = AccentText,
                    textAlign = TextAlign.Center,
                )
            }
            item {
                Text(
                    listOfNotNull(
                            "You have ${BuildConfig.VERSION_NAME}",
                            update.apkSize.takeIf { it > 0 }?.let { Formatter.formatShortFileSize(context, it) },
                        )
                        .joinToString(" · "),
                    fontSize = 14.sp,
                    color = Sub,
                    textAlign = TextAlign.Center,
                )
            }
            val notes = WearUpdateText.notes(update.notes)
            if (notes.isNotEmpty()) item { Text(notes, fontSize = 14.sp, color = Ink, modifier = Modifier.fillMaxWidth()) }
            when (view) {
                WearUpdateView.Offer -> {
                    item {
                        Chip(
                            onClick = { start(update) },
                            label = { Text("Update", fontWeight = FontWeight.SemiBold) },
                            colors = ChipDefaults.primaryChipColors(backgroundColor = Ink, contentColor = CardColor),
                            modifier = Modifier.fillMaxWidth().padding(top = 4.dp),
                        )
                    }
                    item { BackChip("Later", onClose) }
                }
                is WearUpdateView.Progress -> {
                    item {
                        Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.padding(top = 4.dp)) {
                            val fraction = view.fraction
                            if (fraction == null) CircularProgressIndicator(indicatorColor = Coral, modifier = Modifier.size(36.dp))
                            else CircularProgressIndicator(progress = fraction, indicatorColor = Coral, modifier = Modifier.size(36.dp))
                            Text(view.label, fontSize = 14.sp, color = Sub, modifier = Modifier.padding(top = 4.dp))
                        }
                    }
                    if (view.cancellable) item { BackChip("Cancel") { updater.cancel() } }
                    if (slow) {
                        item {
                            Text(
                                "The update is taking longer than expected. You can install it from your phone.",
                                fontSize = 14.sp,
                                color = Sub,
                                textAlign = TextAlign.Center,
                            )
                        }
                        item { OpenOnPhoneChip() }
                    }
                }
                is WearUpdateView.Error -> {
                    item { Text(view.message, fontSize = 14.sp, color = Warn, textAlign = TextAlign.Center) }
                    item {
                        Chip(
                            onClick = { start(update) },
                            label = { Text("Try again", fontWeight = FontWeight.SemiBold) },
                            colors = ChipDefaults.primaryChipColors(backgroundColor = Ink, contentColor = CardColor),
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                    item { BackChip("Later", onClose) }
                }
                WearUpdateView.InstallFromPhone -> {}
            }
        }
    }
}

/** The fallback when the watch won't install from Meterkat. */
private fun ScalingLazyListScope.installFromPhone(update: AvailableUpdate) {
    item {
        Text(
            "A new version of Meterkat is ready",
            fontSize = 24.sp,
            fontWeight = FontWeight.Bold,
            color = AccentText,
            textAlign = TextAlign.Center,
        )
    }
    item {
        Text(
            "This watch needs the update installed from your phone. Open the instructions on your phone.",
            fontSize = 14.sp,
            color = Ink,
            textAlign = TextAlign.Center,
        )
    }
    item { OpenOnPhoneChip() }
}

/** Opens the README's Wear OS section on the paired phone. */
@Composable
private fun OpenOnPhoneChip() {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var result by remember { mutableStateOf<String?>(null) }
    Chip(
        onClick = {
            scope.launch {
                val ok =
                    withContext(Dispatchers.IO) {
                        runCatching {
                                val intent =
                                    Intent(Intent.ACTION_VIEW, WEAR_README_URL.toUri())
                                        .addCategory(Intent.CATEGORY_BROWSABLE)
                                RemoteActivityHelper(context, Executor { it.run() })
                                    .startRemoteActivity(intent)
                                    .get()
                            }
                            .isSuccess
                    }
                result = if (ok) "Opened on your phone" else "Couldn't reach your phone"
            }
        },
        label = { Text("Open on phone") },
        secondaryLabel = { Text(result ?: "README: Wear OS") },
        colors = ChipDefaults.secondaryChipColors(backgroundColor = CardColor),
        modifier = Modifier.fillMaxWidth(),
    )
}

@Composable
private fun BackChip(label: String, onClick: () -> Unit) {
    Chip(
        onClick = onClick,
        label = { Text(label) },
        colors = ChipDefaults.secondaryChipColors(backgroundColor = CardColor),
        modifier = Modifier.fillMaxWidth(),
    )
}
