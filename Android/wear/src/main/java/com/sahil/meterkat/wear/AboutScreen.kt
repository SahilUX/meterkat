package com.sahil.meterkat.wear

import android.content.Intent
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.foundation.layout.size
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import androidx.wear.compose.material.*
import androidx.wear.remote.interactions.RemoteActivityHelper
import java.util.concurrent.Executor
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
internal fun WearAbout() {
    WearList {
        item { Icon(painterResource(R.drawable.ic_meterkat), "Meterkat", Modifier.size(40.dp), tint = androidx.compose.ui.graphics.Color.Unspecified) }
        item { Text("Meterkat", style = MaterialTheme.typography.title1) }
        item { Text("Version ${BuildConfig.VERSION_NAME} (build ${BuildConfig.VERSION_CODE})", style = MaterialTheme.typography.caption1, color = Sub) }
        item { Text("Tracks your AI plan usage.") }
        item { AboutLink("Made by Sahil Saleem", "https://sahilsaleem.com") }
        item { AboutLink("Privacy policy", "https://sahilsaleem.com/apps/meterkat/privacy") }
        item { AboutLink("Send feedback", "mailto:support@sahilsaleem.com?subject=Meterkat%20feedback") }
        item { Text("Open-source licences", style = MaterialTheme.typography.title2) }
        item { Text("Archivo: OFL 1.1\nMeterkat: AGPL-3.0") }
        item { AboutLink("Source code on GitHub ↗", "https://github.com/SahilUX/meterkat") }
        item { AboutLink("Leave a tip ↗", "https://pay.ziina.com/sahil") }
        item { Text("Your provider sign-ins stay on the computer running the companion. Meterkat's apps only read usage numbers from it.", style = MaterialTheme.typography.caption1, color = Sub) }
    }
}

@Composable
private fun AboutLink(label: String, url: String) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var note by remember { mutableStateOf<String?>(null) }
    Chip(onClick = {
        scope.launch {
            val opened = withContext(Dispatchers.IO) {
                runCatching {
                    RemoteActivityHelper(context, Executor { it.run() }).startRemoteActivity(
                        Intent(Intent.ACTION_VIEW, url.toUri()).addCategory(Intent.CATEGORY_BROWSABLE)
                    ).get()
                }.isSuccess
            }
            note = if (opened) "Opened on your phone" else "Couldn't reach your phone"
        }
    }, label = { Text(label, textDecoration = androidx.compose.ui.text.style.TextDecoration.Underline) },
        secondaryLabel = note?.let { message -> { Text(message) } },
        colors = ChipDefaults.secondaryChipColors(backgroundColor = CardColor, contentColor = Ink))
}
