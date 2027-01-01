package com.sahil.meterkat.wear

import android.content.Intent
import androidx.compose.runtime.*
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.layout.size
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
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
        item { Icon(painterResource(R.drawable.ic_about_gauge), null, Modifier.size(96.dp), tint = Color.Unspecified) }
        item { Text("Meterkat", style = MaterialTheme.typography.title1) }
        item {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                Text("Version ${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})", style = MaterialTheme.typography.caption1, color = Sub)
                Text(
                    "Beta",
                    Modifier.clip(RoundedCornerShape(6.dp)).background(WearSurface).padding(horizontal = 8.dp, vertical = 2.dp),
                    style = MaterialTheme.typography.caption1.copy(fontWeight = FontWeight.Bold),
                )
            }
        }
        item { Text("Tracks your AI plan usage.") }
        item { AboutLink("Made by Sahil Saleem", "https://sahilsaleem.com") }
        item { AboutLink("Privacy policy ↗", "https://sahilsaleem.com/apps/meterkat/privacy") }
        item { AboutLink("Send feedback", "mailto:support@sahilsaleem.com?subject=Meterkat%20feedback", "support@sahilsaleem.com") }
        item { Text("Open-source licences", style = MaterialTheme.typography.title2) }
        item { AboutLink("Archivo (SIL Open Font License 1.1) ↗", "https://github.com/google/fonts/blob/main/ofl/archivo/OFL.txt") }
        item { AboutLink("Meterkat (AGPL-3.0) ↗", "https://github.com/SahilUX/meterkat/blob/main/LICENSE") }
        item { AboutLink("GitHub ↗", "https://github.com/SahilUX/meterkat") }
        item { AboutLink("Support my work ↗", "https://pay.ziina.com/sahil") }
        item { Text("Meterkat on your computer sends each provider sign-in only to its own provider. The other apps only read usage numbers from it.", style = MaterialTheme.typography.caption1, color = Sub) }
    }
}

@Composable
private fun AboutLink(label: String, url: String, detail: String? = null) {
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
    }, label = { Text(label) },
        secondaryLabel =
            if (detail != null || note != null) {
                { Text(listOfNotNull(detail, note).joinToString(" · ")) }
            } else null,
        colors = ChipDefaults.secondaryChipColors(backgroundColor = WearSurface, contentColor = Ink))
}
