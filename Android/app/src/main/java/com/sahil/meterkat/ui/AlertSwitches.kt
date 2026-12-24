package com.sahil.meterkat.ui

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.sahil.meterkat.background.Alerts
import com.sahil.meterkat.domain.AlertAccess
import com.sahil.meterkat.domain.AlertSwitchStep
import com.sahil.meterkat.domain.alertSwitchStep
import com.sahil.meterkat.domain.alertSwitchStepAfterAsking

private const val PERMISSION = Manifest.permission.POST_NOTIFICATIONS

private fun canAsk(context: Context): Boolean =
    Build.VERSION.SDK_INT >= 33 &&
        ContextCompat.checkSelfPermission(context, PERMISSION) != PackageManager.PERMISSION_GRANTED

private fun offersRationale(context: Context): Boolean {
    var current = context
    while (current is ContextWrapper && current !is Activity) current = current.baseContext
    return current is Activity && ActivityCompat.shouldShowRequestPermissionRationale(current, PERMISSION)
}

/** Android's notification settings for Meterkat, or for one [channel] of it. */
internal fun notificationSettings(context: Context, channel: String? = null): Intent =
    if (channel != null)
        Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
            .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
            .putExtra(Settings.EXTRA_CHANNEL_ID, channel)
    else
        Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
            .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)

/**
 * Returns what to call when an alert switch is turned on: its channel and a key. [turnOn] gets the
 * key back once Android lets the alert through: at once when it already does, after Android's
 * prompt, or on return from Android's settings. The key is saved, so this also works when Android
 * restarts the app meanwhile; [ready] holds [turnOn] back until saved preferences are loaded.
 */
@Composable
internal fun rememberAlertSwitch(ready: Boolean, turnOn: (String) -> Unit): (channel: String, key: String) -> Unit {
    val context = LocalContext.current
    val currentTurnOn by rememberUpdatedState(turnOn)
    var key by rememberSaveable { mutableStateOf("") }
    var channel by rememberSaveable { mutableStateOf(Alerts.CHANNEL_LIMITS) }
    var rationaleBefore by rememberSaveable { mutableStateOf(false) }
    var explaining by rememberSaveable { mutableStateOf(false) }
    var allowed by rememberSaveable { mutableStateOf(false) }

    val prompt =
        rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
            when (alertSwitchStepAfterAsking(Alerts.access(context, channel), rationaleBefore, offersRationale(context))) {
                AlertSwitchStep.TurnOn -> allowed = true
                AlertSwitchStep.Explain -> explaining = true
                AlertSwitchStep.Ask, AlertSwitchStep.LeaveOff -> Unit
            }
        }
    val settings =
        rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) {
            when (Alerts.access(context, channel)) {
                AlertAccess.Allowed -> allowed = true
                // The app is on now, but this channel still isn't: say so.
                AlertAccess.ChannelOff -> explaining = true
                AlertAccess.AppOff -> Unit
            }
        }
    LaunchedEffect(allowed, ready) {
        if (allowed && ready) {
            allowed = false
            currentTurnOn(key)
        }
    }

    if (explaining) {
        val channelOff = Alerts.access(context, channel) == AlertAccess.ChannelOff
        val name = if (channel == Alerts.CHANNEL_LIMITS) "Limit warnings" else "Reset reminders"
        MeterkatDialog(
            title = if (channelOff) "$name are off in Android" else "Notifications are off",
            onDismiss = { explaining = false },
            confirmLabel = "Open settings",
            onConfirm = {
                explaining = false
                settings.launch(notificationSettings(context, channel.takeIf { channelOff }))
            },
            dismissLabel = "Not now",
        ) {
            Text(
                if (channelOff) "Android is blocking this kind of alert. Turn it on in Android's settings, then come back."
                else "Android is blocking notifications from Meterkat. Allow them in Android's settings, then come back.",
                style = MaterialTheme.typography.bodyLarge,
            )
        }
    }

    return { newChannel, newKey ->
        channel = newChannel
        key = newKey
        when (alertSwitchStep(Alerts.access(context, newChannel), canAsk(context))) {
            AlertSwitchStep.TurnOn -> currentTurnOn(newKey)
            AlertSwitchStep.Ask -> {
                rationaleBefore = offersRationale(context)
                prompt.launch(PERMISSION)
            }
            AlertSwitchStep.Explain -> explaining = true
            AlertSwitchStep.LeaveOff -> Unit
        }
    }
}
