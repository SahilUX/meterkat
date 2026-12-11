package com.sahil.meterkat.ui

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.Toast
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.sahil.meterkat.BuildConfig
import com.sahil.meterkat.R
import com.sahil.meterkat.domain.About
import com.sahil.meterkat.domain.AboutEntry

/** Opens [url] (https or mailto) with the matching app; says so when none can handle it. */
internal fun openAboutLink(context: Context, url: String) {
    val action = if (url.startsWith("mailto:")) Intent.ACTION_SENDTO else Intent.ACTION_VIEW
    try {
        context.startActivity(Intent(action, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    } catch (_: ActivityNotFoundException) {
        Toast.makeText(context, "No app can open this link", Toast.LENGTH_SHORT).show()
    }
}

/** The same rows, in the same order, on every platform (see `About` for the text). */
@Composable
fun AboutScreen(
    modifier: Modifier = Modifier,
    entries: List<AboutEntry> = About.entries(BuildConfig.VERSION_NAME, BuildConfig.VERSION_CODE),
) {
    val context = LocalContext.current
    val colors = MaterialTheme.meterkat
    var showingLicences by remember { mutableStateOf(false) }
    LazyColumn(
        modifier,
        contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = 8.dp, bottom = 32.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        items(entries) { entry ->
            when (entry) {
                is AboutEntry.Header ->
                    Column(
                        Modifier.padding(bottom = 8.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Image(painterResource(R.drawable.ic_about_gauge), null, Modifier.size(96.dp))
                        Text(
                            entry.name,
                            style = MaterialTheme.typography.headlineLarge.copy(fontSize = 44.sp, lineHeight = 42.sp),
                            color = colors.ink,
                        )
                    }
                is AboutEntry.Line -> {
                    if (entry.text.startsWith("Version ")) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text(entry.text, style = MaterialTheme.typography.bodySmall, color = colors.inkSecondary)
                            Text(
                                "Beta",
                                Modifier.heightIn(min = 24.dp)
                                    .background(colors.surface, RoundedCornerShape(6.dp))
                                    .padding(horizontal = 8.dp, vertical = 2.dp),
                                style = MaterialTheme.typography.labelSmall.copy(fontSize = 13.sp, lineHeight = 16.sp, fontWeight = androidx.compose.ui.text.font.FontWeight.Bold),
                                color = colors.ink,
                            )
                        }
                    } else {
                        Text(entry.text, style = MaterialTheme.typography.bodyLarge, color = colors.ink)
                    }
                }
                is AboutEntry.Link ->
                    BrandListRow(
                        entry.text,
                        entry.detail,
                        onClick = { openAboutLink(context, entry.url) },
                    )
                is AboutEntry.Licences ->
                    BrandListRow(
                        entry.title,
                        onClick = { showingLicences = true },
                        trailing = { Text("›", style = MaterialTheme.typography.titleLarge, color = colors.inkSecondary) },
                    )
            }
        }
        item {
            Text(
                About.FOOTNOTE,
                Modifier.padding(top = 16.dp),
                style = MaterialTheme.typography.bodySmall,
                color = colors.inkSecondary,
            )
        }
    }

    val licences = entries.filterIsInstance<AboutEntry.Licences>().firstOrNull()
    if (showingLicences && licences != null) {
        BrandSheet(onDismiss = { showingLicences = false }) { close ->
            SheetFrame(footer = { PrimaryButton("Done", close) }) {
                Text(licences.title, style = MaterialTheme.typography.headlineMedium, color = colors.ink)
                licences.items.forEach { licence ->
                    BrandListRow(
                        licence.name,
                        "Read licence text",
                        onClick = { openAboutLink(context, licence.url) },
                        trailing = { Text("↗", style = MaterialTheme.typography.bodyLarge, color = colors.inkSecondary) },
                    )
                }
            }
        }
    }
}
