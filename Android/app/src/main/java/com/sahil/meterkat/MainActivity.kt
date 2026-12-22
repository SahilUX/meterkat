package com.sahil.meterkat

import android.content.Intent
import android.os.Bundle
import android.os.SystemClock
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.mutableStateOf
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import androidx.fragment.app.FragmentActivity
import com.sahil.meterkat.ui.MeterkatApp
import com.sahil.meterkat.ui.RefreshRate

/** A FragmentActivity so the biometric prompt can show; the UI is still Compose. */
class MainActivity : FragmentActivity() {
    private val incoming = mutableStateOf<String?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        // Keep the splash screen up until the saved clients and settings have loaded, so the
        // first frame never guesses "not paired". The cache is read from disk: no network. The cap
        // stops a storage failure from holding the splash forever.
        val started = SystemClock.uptimeMillis()
        val repository = (application as MeterkatApplication).repository
        installSplashScreen().setKeepOnScreenCondition {
            !repository.state.value.loaded && SystemClock.uptimeMillis() - started < SPLASH_LIMIT_MS
        }
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        // A rotation hands over the same intent again, with a link that was already opened.
        if (savedInstanceState?.getBoolean(LINK_HANDLED) != true) incoming.value = intent.data?.toString()
        setContent {
            MeterkatApp(repository, (application as MeterkatApplication).updater, incoming.value) {
                incoming.value = null
            }
        }
    }

    override fun onResume() {
        super.onResume()
        RefreshRate.requestHighest(this)
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putBoolean(LINK_HANDLED, incoming.value == null)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        incoming.value = intent.data?.toString()
    }

    private companion object {
        const val SPLASH_LIMIT_MS = 3_000L
        const val LINK_HANDLED = "linkHandled"
    }
}
