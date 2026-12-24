package com.sahil.meterkat.ui

import android.annotation.SuppressLint
import android.app.ActivityManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import com.sahil.meterkat.domain.BackgroundUse

internal fun backgroundUse(context: Context): BackgroundUse =
    BackgroundUse.of(
        exempt = context.getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(context.packageName),
        restricted =
            Build.VERSION.SDK_INT >= 28 &&
                context.getSystemService(ActivityManager::class.java).isBackgroundRestricted,
    )

/** How Android limits Meterkat in the background, read again on every return to the app. */
@Composable
internal fun rememberBackgroundUse(): BackgroundUse {
    val context = LocalContext.current
    var use by remember { mutableStateOf(backgroundUse(context)) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { use = backgroundUse(context) }
    return use
}

/**
 * The shortest way to Unrestricted: Android's one-tap question, or the app's own settings page when
 * the person switched background use off, which only that page undoes.
 *
 * Google Play allows the direct question only to apps whose core function breaks without it. A Play
 * build must open ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS instead and drop the permission.
 */
@SuppressLint("BatteryLife")
internal fun openBackgroundUse(context: Context, use: BackgroundUse) {
    val app = Uri.parse("package:${context.packageName}")
    val details = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, app)
    if (use != BackgroundUse.Limited) return context.startActivity(details)
    try {
        context.startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, app))
    } catch (_: ActivityNotFoundException) {
        context.startActivity(details)
    }
}

/** The warning while battery limits can delay alerts and widgets; nothing once they can't. */
@Composable
internal fun BackgroundUseWarning(use: BackgroundUse, modifier: Modifier = Modifier) {
    val text = use.warning ?: return
    val context = LocalContext.current
    val colors = MaterialTheme.meterkat
    Column(modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(colors.amber)) {
        Notice(text, warning = true)
        PlainAction(
            if (use == BackgroundUse.Off) "Open app settings" else "Allow background use",
            { openBackgroundUse(context, use) },
            // Lines the label up with the text beside the icon.
            Modifier.offset(x = 36.dp).padding(bottom = 8.dp),
            color = colors.onAmber,
            underline = true,
        )
    }
}
