package com.sahil.meterkat

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.sahil.meterkat.domain.*
import com.sahil.meterkat.model.*
import com.sahil.meterkat.ui.*
import java.time.Instant

/** Isolated in-memory screenshot harness. This activity and its manifest exist only in debug. */
class DebugScreensActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        // `--ez meterkat_debug_accounts true` shows several accounts of one provider.
        val severalAccounts = intent.getBooleanExtra("meterkat_debug_accounts", false)
        val initial = intent.getStringExtra("meterkat_debug_screen") ?: "clients"
        setContent {
            var page by remember { mutableStateOf(initial.removePrefix("settings.")) }
            val now = remember { Instant.now() }
            var clients by remember { mutableStateOf(listOf(if (severalAccounts) DebugAccounts.client(now) else DemoData.client(now).copy(name = "Studio Mac", role = "owner", routes = listOf(CompanionRoute("local", "https://example.invalid"))))) }
            var preferences by remember { mutableStateOf(if (severalAccounts) DebugAccounts.preferences(now) else UsagePreferences(graphs = true)) }
            val state = ClientMerge.merge(clients, preferences)
            val client = clients.firstOrNull()
            val shown = ProviderList.displayed(state.providers, preferences, now)
            val provider = shown.firstOrNull()
            MeterkatTheme {
                Scaffold(topBar = {
                    Row(Modifier.statusBarsPadding().padding(16.dp)) {
                        Text(if (page == "client" || page == "device" || page.startsWith("account:") || page.startsWith("provider:")) "" else page.replaceFirstChar(Char::uppercase), Modifier.weight(1f), style = MaterialTheme.typography.headlineLarge)
                        if (page == "clients") IconButton({ page = "pair" }) { Icon(Icons.Default.Add, "Pair a client") }
                    }
                }) { padding ->
                    Column(Modifier.padding(padding).fillMaxSize()) {
                        when {
                            page == "clients" -> ClientsScreen(state, { page = "client" }, now, { page = "pair" })
                            page == "client" -> ClientScreen(client, true, now, { page = "pair" },
                                { id, name -> clients = clients.map { if (it.id == id) it.copy(name = name) else it } },
                                { clients = emptyList(); page = "clients" }, {}, { _, _ -> }, { page = "devices" }, { page = "pair" })
                            page == "devices" || page == "device" -> DevicesScreen("Studio Mac", {
                                DeviceList(devices = listOf(DeviceEntry("sample", "Pixel", "viewer", now.minusSeconds(86400).toString(), now.toString())))
                            }, {}, { _, _, done -> done(BiometricGate.Outcome.Cancelled) }, {}, now,
                                initialDevice = if (page == "device") DeviceEntry("sample", "Pixel", "viewer", now.minusSeconds(86400).toString(), now.toString()) else null)
                            page == "settings" -> SettingsScreen(state, { page = it }, {}, { preferences = it })
                            page == "providers" -> ProvidersScreen(state, { page = it }, { preferences = it })
                            page.startsWith("provider:") -> ProviderSettingsScreen(page.substringAfter(':'), state, { page = it }, { preferences = it })
                            // account:<provider>:<its place in the list, from 0>
                            page.startsWith("account:") -> page.split(':').let { (_, id, index) ->
                                ProviderList.accounts(id, state.providers, preferences).getOrNull(index.toInt())
                            }?.let { AccountSettingsScreen(it.identityKey, state, { preferences = it }) }
                            page == "widgets" -> DebugWidgets(state, now)
                            page == "alerts" -> AlertsScreen(state, { page = it }, {})
                            page.startsWith("alerts:") || page.startsWith("provider-alerts:") -> ProviderAlertsScreen(page.substringAfter(':'), state, { preferences = it })
                            page == "display" -> AppearanceScreen(preferences) { preferences = it }
                            page == "about" -> AboutScreen()
                            page.startsWith("update") -> UpdateSheet(
                                AvailableUpdate("99.0.0", "Clearer pages and actions.", "https://example.invalid/sample.apk", 1000000), "2.8.2",
                                when (page) {
                                    "update.progress" -> com.sahil.meterkat.update.UpdatePhase.Downloading(.5f)
                                    "update.error" -> com.sahil.meterkat.update.UpdatePhase.Failed("Couldn't download the update.")
                                    else -> com.sahil.meterkat.update.UpdatePhase.Idle
                                }, {}, {}, {})
                            page == "usage" -> UsagePage(state, true, now, shown, provider, provider?.identityKey.orEmpty(), null, com.sahil.meterkat.update.UpdatePhase.Idle, {}, {}, { _, _ -> page = "window" }, { page = "costs" }, {}, {})
                            page == "window" && provider != null -> WindowDetails(provider, provider.windows.first(), preferences, state.history, now, true, {})
                            page == "costs" && provider != null -> ApiCostSheet(provider, {})
                            page.startsWith("onboarding-provider:") -> SheetBody({}) {
                                ProviderAlertOptions(page.substringAfter(':'), state, { id, change ->
                                    preferences = preferences.copy(providers = preferences.providers + (id to change(preferences.providers[id] ?: ProviderPreferences())))
                                }, {})
                            }
                            page.startsWith("onboarding.") -> OnboardingScreen(state, remember { SnackbarHostState() }, false, { _, _ -> }, {}, {}, null, {}, {}, {}, initialStep = OnboardingStep.entries.firstOrNull { it.name.equals(page.substringAfter('.'), true) } ?: OnboardingStep.Welcome)
                            else -> SetupScreen({}, { page = "pair" }, null)
                        }
                        if (page == "pair" || page == "owner") PairingDialog("", false, if (page == "owner") client else null, { page = "clients" }, {})
                    }
                }
            }
        }
    }
}
