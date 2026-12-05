package com.sahil.meterkat.ui

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.Toast
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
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
    LazyColumn(
        modifier,
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 32.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        items(entries) { entry ->
            when (entry) {
                is AboutEntry.Header ->
                    Row(
                        Modifier.padding(bottom = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(16.dp),
                    ) {
                        Image(painterResource(R.drawable.ic_about_gauge), null, Modifier.size(64.dp))
                        Text(entry.name, style = MaterialTheme.typography.headlineLarge, color = colors.ink)
                    }
                is AboutEntry.Line ->
                    Text(entry.text, style = MaterialTheme.typography.bodyLarge, color = colors.ink)
                is AboutEntry.Link ->
                    Text(
                        entry.text,
                        Modifier.fillMaxWidth()
                            .heightIn(min = 48.dp)
                            .clickable(role = Role.Button) { openAboutLink(context, entry.url) }
                            .wrapContentHeight(Alignment.CenterVertically),
                        style = MaterialTheme.typography.labelLarge,
                        color = colors.ink,
                        textDecoration = TextDecoration.Underline,
                    )
                is AboutEntry.Licences ->
                    Column(Modifier.padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(entry.title, style = MaterialTheme.typography.labelLarge, color = colors.ink)
                        entry.items.forEach {
                            Text(it, style = MaterialTheme.typography.bodySmall, color = colors.inkSecondary)
                        }
                    }
            }
        }
        item {
            Text(
                About.FOOTNOTE,
                Modifier.padding(top = 16.dp),
                style = MaterialTheme.typography.bodyLarge,
                color = colors.ink,
            )
        }
    }
}
