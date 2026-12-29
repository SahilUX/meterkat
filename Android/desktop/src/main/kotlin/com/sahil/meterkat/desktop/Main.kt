package com.sahil.meterkat.desktop

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.Typography
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.platform.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Window
import androidx.compose.ui.window.application
import androidx.compose.ui.window.rememberWindowState
import com.sahil.meterkat.domain.DemoData
import com.sahil.meterkat.domain.ShownValue
import com.sahil.meterkat.model.title
import com.sahil.meterkat.ui.MeterkatContentTheme
import com.sahil.meterkat.ui.UsageChart
import com.sahil.meterkat.ui.UsageLegend
import java.nio.file.Path
import java.time.Instant
import kotlin.io.path.isRegularFile

fun main() {
    startCompanion()
    application {
        Window(onCloseRequest = ::exitApplication, title = "Meterkat", state = rememberWindowState(width = 640.dp, height = 640.dp)) {
            val owner = window
            LaunchedEffect(owner) { runMemoryProbe(owner) }
            MeterkatContentTheme(isSystemInDarkTheme(), desktopTypography) {
                UsagePreview()
            }
        }
    }
}

private val desktopTypography = Typography().let { base ->
    val display = FontFamily(Font("archivo_display.ttf", FontWeight.Black))
    val regular = FontFamily(Font("archivo_regular.ttf"))
    val medium = FontFamily(Font("archivo_medium.ttf", FontWeight.Medium))
    val semibold = FontFamily(Font("archivo_semibold.ttf", FontWeight.SemiBold))
    base.copy(
        headlineLarge = base.headlineLarge.copy(fontFamily = display, fontWeight = FontWeight.Black, fontSize = 34.sp, lineHeight = 38.sp),
        displayMedium = base.displayMedium.copy(fontFamily = display, fontWeight = FontWeight.Black, fontSize = 40.sp, lineHeight = 44.sp),
        titleLarge = base.titleLarge.copy(fontFamily = semibold, fontWeight = FontWeight.SemiBold, fontSize = 20.sp, lineHeight = 26.sp),
        bodyLarge = base.bodyLarge.copy(fontFamily = medium, fontWeight = FontWeight.Medium),
        bodySmall = base.bodySmall.copy(fontFamily = regular, fontSize = 14.sp, lineHeight = 20.sp),
    )
}

@Composable
private fun UsagePreview() {
    val now = remember { Instant.now() }
    val client = remember { DemoData.client(now) }
    val provider = requireNotNull(client.snapshot).providers.first()
    Surface(Modifier.fillMaxSize()) {
        Column(
            Modifier.verticalScroll(rememberScrollState()).padding(24.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Text("Usage", style = MaterialTheme.typography.headlineLarge)
            Text("${provider.name} · ${client.name}", style = MaterialTheme.typography.bodyLarge)
            provider.windows.forEach { window ->
                val points = client.history?.series.orEmpty().firstOrNull { it.window == window.id && it.provider == provider.id }
                Column {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(window.title, Modifier.weight(1f).alignByBaseline(), style = MaterialTheme.typography.titleLarge)
                        val value = ShownValue.of(window.reportedPercent(now), remaining = false)
                        Text("${value.toInt()}%", Modifier.alignByBaseline(), style = MaterialTheme.typography.displayMedium)
                        Text("used", Modifier.alignByBaseline(), style = MaterialTheme.typography.bodySmall)
                    }
                    UsageChart(
                        window, points?.points.orEmpty(), remaining = false, now,
                        modifier = Modifier.fillMaxWidth().height(144.dp),
                        providerName = provider.name, updatedAt = now,
                    )
                }
            }
            UsageLegend()
        }
    }
}

private fun startCompanion() {
    val dir = System.getProperty("compose.application.resources.dir") ?: return
    val resources = Path.of(dir)
    val windows = System.getProperty("os.name").startsWith("Windows")
    val python = resources.resolve(if (windows) "python/python.exe" else "python/bin/python3")
    val bootstrap = resources.resolve("companion/desktop_bootstrap.py")
    if (!python.isRegularFile() || !bootstrap.isRegularFile()) return
    val probeLog = System.getenv("METERKAT_DESKTOP_PROBE_DIR")?.let { Path.of(it, "bootstrap.log").toFile() }
    ProcessBuilder(python.toString(), "-E", "-s", bootstrap.toString())
        // On Windows NUL is a character device. A pipe keeps Python out of terminal pairing mode.
        .redirectError(probeLog?.let(ProcessBuilder.Redirect::appendTo) ?: ProcessBuilder.Redirect.DISCARD)
        .start().outputStream.close()
}
