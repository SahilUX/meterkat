package com.sahil.meterkat.wear

import android.os.Bundle
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.input.rotary.onRotaryScrollEvent
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.wear.compose.foundation.lazy.ScalingLazyColumn
import androidx.wear.compose.foundation.lazy.items
import androidx.wear.compose.foundation.lazy.rememberScalingLazyListState
import androidx.wear.compose.material.*
import androidx.wear.compose.navigation.SwipeDismissableNavHost
import androidx.wear.compose.navigation.composable
import androidx.wear.compose.navigation.rememberSwipeDismissableNavController
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.sahil.meterkat.domain.AccountName
import com.sahil.meterkat.update.AppUpdater
import com.sahil.meterkat.update.CheckOutcome
import com.sahil.meterkat.update.UpdateState
import com.google.android.gms.wearable.*
import com.sahil.meterkat.wear.R
import kotlinx.coroutines.tasks.await
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.Duration
import java.time.ZoneId
import java.time.format.TextStyle
import java.util.Locale

internal val Coral = Color(0xFFFFB000)
internal val AccentText = Color.White
internal val Ink = Color.White
internal val Sub = Color(0xFFBDBDBD)
internal val CardColor = Color(0xFF111111)
internal val WearSurface = Color(0xFF242424)
internal val Warn = Color(0xFFFF6B7D)
internal val Archivo = androidx.compose.ui.text.font.FontFamily(
    androidx.compose.ui.text.font.Font(R.font.archivo_regular),
    androidx.compose.ui.text.font.Font(R.font.archivo_medium, FontWeight.Medium),
    androidx.compose.ui.text.font.Font(R.font.archivo_semibold, FontWeight.SemiBold),
)
internal val Display = androidx.compose.ui.text.font.FontFamily(
    androidx.compose.ui.text.font.Font(R.font.archivo_display, FontWeight.Black),
)

@Composable
internal fun WearTheme(content: @Composable () -> Unit) {
    val body = androidx.compose.ui.text.TextStyle(fontFamily = Archivo, fontSize = 16.sp, color = Ink)
    MaterialTheme(
        colors = Colors(primary = Ink, onPrimary = CardColor, background = CardColor,
            surface = WearSurface, onSurface = Ink, onBackground = Ink),
        typography = Typography(
            title1 = body.copy(fontFamily = Display, fontSize = 24.sp),
            title2 = body.copy(fontSize = 17.sp, fontWeight = FontWeight.SemiBold),
            body1 = body, body2 = body, caption1 = body.copy(fontSize = 14.sp),
            button = body.copy(fontWeight = FontWeight.Medium),
        ),
        content = content,
    )
}

class MainActivity : ComponentActivity(), DataClient.OnDataChangedListener {
    private var providers by mutableStateOf<List<WatchProvider>>(emptyList())
    private var updated by mutableStateOf("")
    private var attached by mutableStateOf(false)
    private val updater get() = (application as MeterkatWearApplication).updater

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            WearTheme {
                WatchApp(providers, updated, attached, updater)
            }
        }
    }

    override fun onResume() {
        super.onResume()
        Wearable.getDataClient(this).addListener(this)
        attached = true
        lifecycleScope.launch { readSnapshot() }
        // At most every 12 hours, release builds only, silent when it fails.
        lifecycleScope.launch { updater.checkIfDue() }
    }

    override fun onPause() {
        Wearable.getDataClient(this).removeListener(this)
        attached = false
        super.onPause()
    }

    override fun onDataChanged(events: DataEventBuffer) {
        val hasUsage = events.any { it.dataItem.uri.path == "/meterkat/usage" }
        if (hasUsage) lifecycleScope.launch { readSnapshot() }
    }

    private suspend fun readSnapshot() {
        UsageStore.refreshFromDataLayer(this)?.let { snapshot ->
            providers = snapshot.providers
            updated = snapshot.generatedAt?.toString().orEmpty()
        }
    }
}

@Composable
internal fun WatchApp(providers: List<WatchProvider>, updated: String, attached: Boolean, updater: AppUpdater, startDestination: String = "home") {
    val nav = rememberSwipeDismissableNavController()
    val updates by updater.state.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()
    var checkNote by remember { mutableStateOf<String?>(null) }
    SwipeDismissableNavHost(nav, startDestination = startDestination) {
        composable("home") {
            WatchDashboard(
                providers,
                updated,
                attached,
                updates,
                checkNote,
                openProvider = { nav.navigate("provider/${android.net.Uri.encode(it)}") },
                openSettings = { nav.navigate("settings") },
                openUpdate = { nav.navigate("update") },
                checkForUpdates = {
                    scope.launch {
                        checkNote =
                            when (val outcome = updater.checkNow()) {
                                CheckOutcome.UpToDate -> "Up to date"
                                is CheckOutcome.Found -> null.also { nav.navigate("update") }
                                is CheckOutcome.Failed -> "Couldn't check. Try again."
                            }
                    }
                },
            )
        }
        composable("provider/{key}") { entry ->
            val provider = providers.find { it.key == entry.arguments?.getString("key") }
            LaunchedEffect(provider) { if (provider == null) nav.popBackStack() }
            if (provider != null) WearList {
                provider.let { p ->
                    item { Text(p.name, style = MaterialTheme.typography.title1) }
                    accountOf(p, providers)?.let { account ->
                        item {
                            Text(AccountName.wrapping(account.full), color = Sub, fontSize = 14.sp, maxLines = 2, textAlign = TextAlign.Center,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.fillMaxWidth().semantics { contentDescription = account.spoken })
                        }
                    }
                    p.windows.sortedBy { windowRank(it.id) }.forEachIndexed { index, window -> item { LimitValue(p, window, index == 0) } }
                    if (p.windows.isEmpty()) item { Text("No limits reported", color = Sub) }
                    item { Text(syncStatus(providers, updated), fontSize = 14.sp, color = Sub) }
                }
            }
        }
        composable("settings") {
            WearList {
                item { Text("Settings", style = MaterialTheme.typography.title1) }
                aboutItems(updates, checkNote) {
                    scope.launch {
                        checkNote = when (updater.checkNow()) {
                            CheckOutcome.UpToDate -> "Up to date"
                            is CheckOutcome.Found -> null.also { nav.navigate("update") }
                            is CheckOutcome.Failed -> "Couldn't check. Try again."
                        }
                    }
                }
                item { PlainChip("About") { nav.navigate("about") } }
            }
        }
        composable("about") { WearAbout() }
        composable("update") { UpdateScreen(updater, updates, onClose = { nav.popBackStack() }) }
    }
}

@Composable
internal fun WearList(content: androidx.wear.compose.foundation.lazy.ScalingLazyListScope.() -> Unit) {
    val state = rememberScalingLazyListState()
    val scope = rememberCoroutineScope()
    val focus = remember { androidx.compose.ui.focus.FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    Scaffold(modifier = Modifier.background(CardColor), timeText = { TimeText() },
        positionIndicator = { PositionIndicator(state) }) {
        ScalingLazyColumn(state = state,
            modifier = Modifier.fillMaxSize().onRotaryScrollEvent {
                scope.launch { state.scrollBy(it.verticalScrollPixels) }; true
            }.focusRequester(focus).focusable(),
            contentPadding = PaddingValues(horizontal = 24.dp, vertical = 32.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
            horizontalAlignment = Alignment.CenterHorizontally, content = content)
    }
}

@Composable
internal fun PlainChip(label: String, onClick: () -> Unit) {
    Chip(onClick = onClick, label = { Text(label) },
        colors = ChipDefaults.secondaryChipColors(backgroundColor = WearSurface, contentColor = Ink),
        modifier = Modifier.fillMaxWidth())
}

@Composable
private fun WatchDashboard(
    providers: List<WatchProvider>, updated: String, attached: Boolean,
    updates: UpdateState, checkNote: String?, openProvider: (String) -> Unit,
    openSettings: () -> Unit, openUpdate: () -> Unit, checkForUpdates: () -> Unit,
) {
    WearList {
        item { Text("Meterkat", style = MaterialTheme.typography.title1) }
        updates.available?.let { update -> item { UpdateChip(update, openUpdate) } }
        if (providers.isEmpty()) {
            item { Text("Open Meterkat on your phone", color = Ink, textAlign = TextAlign.Center) }
        } else {
            providers.forEachIndexed { index, provider ->
                val window = provider.windows.minByOrNull { windowRank(it.id) }
                item {
                    Column(Modifier.fillMaxWidth().clickable { openProvider(provider.key) }) {
                        Icon(androidx.compose.ui.res.painterResource(providerIcon(provider.id)), null,
                            Modifier.size(18.dp), tint = Color(providerTint(provider.id)))
                        val account = accountOf(provider, providers)
                        if (window != null) LimitValue(provider, window, index == 0, account)
                        else {
                            Text(provider.name, fontSize = 17.sp)
                            account?.let { AccountText(it) }
                            Text(provider.status.replace('_', ' '), fontSize = 14.sp, color = Sub)
                        }
                    }
                }
            }
            item { Text(syncStatus(providers, updated), color = Sub, fontSize = 14.sp) }
        }
        item { PlainChip("Settings", openSettings) }
    }
}

@Composable
private fun AccountText(account: WatchAccount) {
    Text(account.short(20), color = Sub, fontSize = 14.sp, maxLines = 1, textAlign = TextAlign.Center,
        overflow = TextOverflow.Ellipsis, modifier = Modifier.semantics { contentDescription = account.spoken })
}

@Composable
internal fun LimitValue(provider: WatchProvider, window: WatchWindow, primary: Boolean, account: WatchAccount? = null) {
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
        Text("${provider.name} · ${window.label}", fontSize = 17.sp, textAlign = TextAlign.Center)
        account?.let { AccountText(it) }
        Text("${window.effectivePercent(Instant.now()).toInt()}% used",
            fontSize = if (primary) 36.sp else 24.sp,
            fontFamily = Display, fontWeight = FontWeight.Black,
            style = androidx.compose.ui.text.TextStyle(fontFeatureSettings = "tnum"))
        Text(wearReset(window, Instant.now()), color = Sub, fontSize = 14.sp, textAlign = TextAlign.Center)
    }
}

internal fun wearReset(window: WatchWindow, now: Instant): String {
    val reset = window.resetInstant ?: return "Reset time unavailable"
    return if (reset <= now) "This window has reset. Refresh on your phone."
    else "Resets in ${WatchUsageLogic.countdown(Duration.between(now, reset).seconds)}"
}

internal fun syncStatus(providers: List<WatchProvider>, updated: String, now: Instant = Instant.now()): String {
    val time = runCatching { Instant.parse(updated) }.getOrNull() ?: return "No sync time"
    val age = Duration.between(time, now).coerceAtLeast(Duration.ZERO)
    val cached = age > WatchUsageLogic.StaleAfter || providers.any { it.stale || it.sourceIsStale }
    return "${if (cached) "Cached" else "Synced"} · ${WatchUsageLogic.ago(age)}"
}
