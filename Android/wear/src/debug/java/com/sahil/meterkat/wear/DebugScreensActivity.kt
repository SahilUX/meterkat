package com.sahil.meterkat.wear

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import com.sahil.meterkat.domain.AvailableUpdate
import com.sahil.meterkat.update.UpdatePhase
import com.sahil.meterkat.update.UpdateState
import java.time.Instant

/** Debug-only sample data. No snapshot is written or sent over the Data Layer. */
class DebugScreensActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val screen = intent.getStringExtra("meterkat_debug_screen") ?: "home"
        val now = Instant.now()
        val providers = listOf(WatchProvider("claude", "Claude", status = "ok", windows = listOf(
            WatchWindow("five_hour", "5-hour", 32.0, now.plusSeconds(11400).toString(), 18000),
            WatchWindow("weekly", "Weekly", 75.0, now.plusSeconds(240000).toString(), 604800))))
        val updater = (application as MeterkatWearApplication).updater
        setContent {
            WearTheme {
                if (screen.startsWith("update")) UpdateScreen(updater, UpdateState(
                    available = AvailableUpdate("99.0.0", "Clearer pages and actions.", "https://example.invalid/sample.apk", 1000000),
                    phase = when (screen) {
                        "update.progress" -> UpdatePhase.Downloading(.5f)
                        "update.phone" -> UpdatePhase.Failed("Install from phone", refused = true)
                        "update.verify" -> UpdatePhase.Verifying
                        "update.install" -> UpdatePhase.Installing
                        "update.error" -> UpdatePhase.Failed("Couldn't download the update.")
                        else -> UpdatePhase.Idle
                    }), {})
                else WatchApp(if (screen == "empty") emptyList() else providers, now.toString(), true, updater,
                    if (screen == "empty") "home" else if (screen == "provider") "provider/0" else screen)
            }
        }
    }
}
