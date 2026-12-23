@file:OptIn(
    androidx.compose.material3.ExperimentalMaterial3Api::class,
    androidx.compose.animation.core.ExperimentalTransitionApi::class,
)

package com.sahil.meterkat.ui

import android.Manifest
import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.activity.compose.PredictiveBackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.Crossfade
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.core.FastOutLinearInEasing
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.SeekableTransitionState
import androidx.compose.animation.core.rememberTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandHorizontally
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkHorizontally
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.Alignment
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import com.sahil.meterkat.R
import com.sahil.meterkat.data.MeterkatRepository
import com.sahil.meterkat.domain.ProviderList
import com.sahil.meterkat.domain.StartScreen
import com.sahil.meterkat.domain.UsageOutlook
import com.sahil.meterkat.domain.isRejectedNow
import com.sahil.meterkat.domain.startScreen
import com.sahil.meterkat.model.*
import com.sahil.meterkat.update.AppUpdater
import com.sahil.meterkat.update.CheckOutcome
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlinx.coroutines.*

@Composable
fun MeterkatApp(repository: MeterkatRepository, updater: AppUpdater, incoming: String?, consume: () -> Unit) {
    val model: MeterkatViewModel =
        androidx.lifecycle.viewmodel.compose.viewModel(
            factory = MeterkatViewModel.factory(repository)
        )
    val state by model.state.collectAsStateWithLifecycle()
    val demo by model.demo.collectAsStateWithLifecycle()
    val updates by updater.state.collectAsStateWithLifecycle()
    var updateSheet by rememberSaveable { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    var page by rememberSaveable { mutableStateOf("usage") }
    // The device open on a Devices page; the top bar's back closes it before leaving the page.
    var deviceSelection by rememberSaveable { mutableStateOf<String?>(null) }
    LaunchedEffect(page) { if (!page.startsWith("devices:")) deviceSelection = null }
    var selection by rememberSaveable { mutableStateOf("") }
    var detailWindow by rememberSaveable { mutableStateOf<String?>(null) }
    var costsFor by rememberSaveable { mutableStateOf<String?>(null) }
    var pairLink by rememberSaveable { mutableStateOf<String?>(null) }
    var replaceId by rememberSaveable { mutableStateOf<String?>(null) }
    var ownerFor by rememberSaveable { mutableStateOf<String?>(null) }
    val pairing by model.pairing.collectAsStateWithLifecycle()
    val snackbar = remember { SnackbarHostState() }
    var resumed by remember { mutableStateOf(false) }
    var now by remember { mutableStateOf(Instant.now()) }
    fun action(block: suspend () -> Unit) {
        model.perform(block)
    }
    val notificationPermission =
        rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
            if (granted) action { repository.refresh() }
        }
    fun permission() {
        if (
            Build.VERSION.SDK_INT >= 33 &&
                ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.POST_NOTIFICATIONS,
                ) != android.content.pm.PackageManager.PERMISSION_GRANTED
        )
            notificationPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
        else
            context.startActivity(
                Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                    .putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, context.packageName)
            )
    }
    // Installing needs "Install unknown apps" for Meterkat. Coming back from that setting carries
    // on with the update, also if Android restarted the app meanwhile.
    val unknownSources =
        rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) {
            val update = updater.state.value.available
            if (update != null && updater.canInstall()) updater.install(update)
            else if (update != null) updater.installNotAllowed()
        }
    fun startUpdate() {
        val update = updates.available ?: return
        if (updater.canInstall()) updater.install(update)
        else
            unknownSources.launch(
                Intent(
                    android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:${context.packageName}"),
                )
            )
    }
    fun checkForUpdates() {
        scope.launch {
            when (val outcome = updater.checkNow()) {
                CheckOutcome.UpToDate -> snackbar.showSnackbar("Meterkat is up to date.")
                is CheckOutcome.Found -> updateSheet = true
                is CheckOutcome.Failed -> snackbar.showSnackbar(outcome.message)
            }
        }
    }
    LaunchedEffect(updater) { updater.checkIfDue() }
    // Only offered while nothing is paired, and not again while the sample data is showing.
    val enterDemo = {
        model.enterDemo()
        page = "usage"
        selection = ""
        detailWindow = null
    }
    // Onboarding is decided once, when saved data has loaded: a fresh install gets the walkthrough,
    // and pairing during it must not end it. Finishing it (or starting the sample data) clears this.
    var walkthrough by rememberSaveable { mutableStateOf<Boolean?>(null) }
    LaunchedEffect(state.loaded) {
        if (state.loaded && walkthrough == null)
            walkthrough = startScreen(state, demo) == StartScreen.Onboarding
    }
    val screen = startScreen(state, demo, walkthrough == true)
    val startDemo: (() -> Unit)? = if (screen == StartScreen.NotPaired) enterDemo else null
    val finishOnboarding = {
        walkthrough = false
        model.completeOnboarding()
    }
    // The page stack: `page` is the visible page, and the transition state follows it. Back
    // gestures seek the same transition by hand, so the page moves with the finger.
    val pageState = remember { SeekableTransitionState(page) }
    val pageTransition = rememberTransition(pageState, label = "page")
    val slidePx =
        with(LocalDensity.current) { 30.dp.roundToPx() } *
            if (LocalLayoutDirection.current == LayoutDirection.Rtl) -1 else 1
    LaunchedEffect(page) {
        if (pageState.currentState != page || pageState.targetState != page) pageState.animateTo(page)
    }
    LaunchedEffect(model) { model.events.collect { snackbar.showSnackbar(it) } }
    val view = LocalView.current
    LaunchedEffect(model, view) {
        model.pairingOutcomes.collect { Haptics.play(view, if (it) Haptics.Event.SUCCESS else Haptics.Event.ERROR) }
    }
    LaunchedEffect(pairing.done) {
        if (!pairing.done) return@LaunchedEffect
        val message =
            if (!pairing.reached) "Pairing saved, but usage didn't load."
            else if (ownerFor == null) "Client paired."
            else "Owner access added."
        if (ownerFor == null) {
            page = "usage"
            selection = ""
        }
        pairLink = null
        ownerFor = null
        scope.launch { snackbar.showSnackbar(message) }
        model.clearPairing()
    }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { resumed = true }
    LifecycleEventEffect(Lifecycle.Event.ON_PAUSE) { resumed = false }
    LaunchedEffect(resumed) { model.foreground(resumed) }
    // The system's install confirmation opens only while Meterkat is in front.
    LaunchedEffect(updates.confirmation, resumed) {
        val confirmation = updates.confirmation
        if (resumed && confirmation != null) {
            val opened =
                try {
                    context.startActivity(confirmation)
                    true
                } catch (_: android.content.ActivityNotFoundException) {
                    false
                }
            updater.confirmationShown(opened)
        }
    }
    DisposableEffect(model) { onDispose { model.foreground(false) } }
    LaunchedEffect(resumed) {
        if (resumed)
            while (isActive) {
                now = Instant.now()
                delay(30_000)
            }
    }
    LaunchedEffect(incoming) {
        incoming?.let { raw ->
            val uri = Uri.parse(raw)
            when {
                uri.scheme == "meterkat" && uri.host == "pair" && pairing.busy ->
                    android.widget.Toast.makeText(
                            context,
                            "Still pairing. Open the link again when it's done.",
                            android.widget.Toast.LENGTH_LONG,
                        )
                        .show()
                uri.scheme == "meterkat" && uri.host == "pair" -> {
                    pairLink = raw
                    replaceId = null
                    ownerFor = null
                    model.clearPairing()
                }
                uri.scheme == "meterkat" && uri.host == "open" -> {
                    page = "usage"
                    selection = uri.getQueryParameter("account").orEmpty()
                    detailWindow = uri.getQueryParameter("window")
                }
                else -> snackbar.showSnackbar("Use a Meterkat link.")
            }
            consume()
        }
    }
    PredictiveBackHandler(enabled = page != "usage") { progress ->
        val previous = previousPage(page)
        try {
            progress.collect { pageState.seekTo(it.progress, previous) }
            pageState.animateTo(previous)
            page = previous
        } catch (e: CancellationException) {
            pageState.animateTo(pageState.currentState)
            throw e
        }
    }
    var addingProvider by rememberSaveable { mutableStateOf(false) }
    val visible = ProviderList.sorted(state.providers, state.preferences).filter { state.preferences.providers[it.id]?.enabled != false }
    val selected =
        if (selection.isEmpty()) visible.firstOrNull()
        else visible.firstOrNull { it.identityKey == selection }
    MeterkatTheme {
        Crossfade(screen == StartScreen.Onboarding, animationSpec = tween(300), label = "onboarding") { onboarding ->
        if (onboarding)
            OnboardingScreen(
                state,
                snackbar,
                pairingLinkOpen = pairLink != null,
                probe = { id, route -> repository.probe(id, route) },
                scan = { scanPairingCode(context, { pairLink = it }) { scope.launch { snackbar.showSnackbar(it) } } },
                paste = { pairLink = "" },
                tryDemo =
                    if (state.clients.isEmpty()) {
                        {
                            finishOnboarding()
                            enterDemo()
                        }
                    } else null,
                savePreferences = { model.savePreferences(it) },
                notificationsGranted = { action { repository.refresh() } },
                finish = finishOnboarding,
            )
        else
        BoxWithConstraints(Modifier.fillMaxSize()) {
            val wide = maxWidth >= 700.dp
            val topLevel = page == "usage" || page == "settings"
            Scaffold(
                containerColor = MaterialTheme.colorScheme.background,
                snackbarHost = { SnackbarHost(snackbar) },
                topBar = {
                    // Usage draws its own header inside the page, so it scrolls with the graphs.
                    if (page == "usage") Spacer(Modifier.statusBarsPadding())
                    else PageHeader(
                        // A client page's hero is the client's own name with its rename pen, so the bar shows only Back.
                        if (page.startsWith("client:")) "" else pageTitle(page),
                        if (topLevel) null else ({ if (page.startsWith("devices:") && deviceSelection != null) deviceSelection = null else page = previousPage(page) }),
                        when (page) {
                            "clients" -> ({ pairLink = ""; replaceId = null; ownerFor = null })
                            "providers" -> ({ addingProvider = true })
                            else -> null
                        },
                        if (page == "providers") "Add a provider" else "Pair a client",
                    ) {
                        if (page == "providers" && ProviderList.added(state.preferences, state.providers).size > 1)
                            ProviderSortMenu(state.preferences) { model.savePreferences(it) }
                    }
                },
                bottomBar = { if (!wide) MainNavigation(page) { page = it } },
            ) { padding ->
                Column(Modifier.padding(padding).fillMaxSize()) {
                Row(Modifier.weight(1f).fillMaxWidth()) {
                    if (wide)
                        NavigationRail(containerColor = MaterialTheme.meterkat.navBar) {
                            NavigationRailItem(
                                page == "usage",
                                { page = "usage" },
                                { Icon(Icons.Default.Speed, null) },
                                label = { Text("Usage") },
                                colors = railItemColors(),
                            )
                            NavigationRailItem(
                                page != "usage",
                                { page = "settings" },
                                { Icon(Icons.Default.Settings, null) },
                                label = { Text("Settings") },
                                colors = railItemColors(),
                            )
                        }
                    Box(
                        Modifier.weight(1f).fillMaxHeight(),
                        contentAlignment = Alignment.TopCenter,
                    ) {
                        Box(Modifier.widthIn(max = 720.dp).fillMaxSize()) {
                            pageTransition.AnimatedContent(
                                Modifier.fillMaxSize(),
                                transitionSpec = { pageTransition(initialState, targetState, slidePx) },
                                contentKey = { it },
                            ) { shown ->
                            when {
                                shown == "usage" ->
                                    PullToRefreshBox(
                                        isRefreshing = state.loading,
                                        onRefresh = { Haptics.play(view, Haptics.Event.COMMIT); model.refresh() },
                                        modifier = Modifier.fillMaxSize(),
                                    ) {
                                        if (screen == StartScreen.Loading)
                                            // The system splash screen covers this; it stays blank
                                            // rather than guess "not paired".
                                            Box(Modifier.fillMaxSize())
                                        else if (screen == StartScreen.NotPaired)
                                            SetupScreen(
                                                scan = { scanPairingCode(context, { pairLink = it }) { scope.launch { snackbar.showSnackbar(it) } } },
                                                paste = { pairLink = "" },
                                                tryDemo = startDemo,
                                            )
                                        else
                                            UsagePage(
                                                state = state,
                                                demo = demo,
                                                now = now,
                                                visible = visible,
                                                selected = selected,
                                                selection = selection,
                                                banner =
                                                    updates.available?.takeIf { updates.showBanner(now.toEpochMilli()) },
                                                updatePhase = updates.phase,
                                                openUpdate = { updateSheet = true },
                                                onSelect = {
                                                    selection = it
                                                    detailWindow = null
                                                },
                                                onOpenWindow = { providerKey, windowId ->
                                                    selection = providerKey
                                                    detailWindow = windowId
                                                },
                                                onOpenCosts = { costsFor = it },
                                                refresh = { model.refresh() },
                                                exitDemo = {
                                                    model.exitDemo()
                                                    page = "usage"
                                                    selection = ""
                                                    detailWindow = null
                                                },
                                            )
                                    }
                                shown == "settings" ->
                                    SettingsScreen(
                                        if (demo) state.copy(clients = emptyList()) else state,
                                        { page = it },
                                        update = { prefs -> model.savePreferences(prefs) },
                                        updates = updates,
                                        checkForUpdates = { checkForUpdates() },
                                        openUpdate = { updateSheet = true },
                                        setAutoCheck = { updater.setAutoCheck(it) },
                                        demo = demo,
                                        startDemo = if (state.clients.isEmpty() && !demo) enterDemo else null,
                                        exitDemo = {
                                            model.exitDemo()
                                            page = "usage"
                                            selection = ""
                                            detailWindow = null
                                        },
                                        onExport = {
                                            action {
                                                val text =
                                                    context.assets
                                                        .open("meterkat-skill.md")
                                                        .bufferedReader()
                                                        .use { it.readText() }
                                                context.startActivity(
                                                    Intent.createChooser(
                                                        Intent(Intent.ACTION_SEND).apply {
                                                            type = "text/plain"
                                                            putExtra(Intent.EXTRA_TEXT, text)
                                                            putExtra(
                                                                Intent.EXTRA_TITLE,
                                                                "Meterkat skill",
                                                            )
                                                        },
                                                        "Save Meterkat skill",
                                                    )
                                                )
                                            }
                                        },
                                    )
                                shown == "clients" ->
                                    ClientsScreen(
                                        if (demo) state.copy(clients = emptyList()) else state,
                                        open = { id -> page = "client:$id" },
                                        now = now,
                                        pair = { pairLink = ""; replaceId = null; ownerFor = null },
                                    )
                                shown.startsWith("client:") -> {
                                    val clients = if (demo) emptyList() else state.clients
                                    val id = shown.substringAfter(':')
                                    ClientScreen(
                                        clients.firstOrNull { it.id == id },
                                        isDefault = clients.firstOrNull()?.id == id,
                                        now = now,
                                        replace = { cid ->
                                            pairLink = ""
                                            replaceId = cid
                                            ownerFor = null
                                        },
                                        rename = { cid, name -> action { repository.rename(cid, name) } },
                                        remove = { cid ->
                                            page = "clients"
                                            action { repository.remove(cid) }
                                        },
                                        makeDefault = { cid -> action { repository.makeDefault(cid) } },
                                        probe = { cid, route ->
                                            action { snackbar.showSnackbar(repository.probe(cid, route)) }
                                        },
                                        openDevices = { cid -> page = "devices:$cid" },
                                        getOwnerAccess = { cid ->
                                            pairLink = ""
                                            replaceId = null
                                            ownerFor = cid
                                        },
                                    )
                                }
                                shown.startsWith("devices:") -> {
                                    val client =
                                        state.clients.firstOrNull { it.id == shown.substringAfter(':') }
                                    val activity = LocalContext.current.findFragmentActivity()
                                    // Viewer-only clients have no Devices screen.
                                    if (client == null || !client.isOwner || activity == null)
                                        Box(Modifier.padding(16.dp)) {
                                            Notice(
                                                if (client?.authRejected == true)
                                                    "This phone's access was revoked. Pair this client again."
                                                else "Devices need owner access on this client."
                                            )
                                        }
                                    else
                                        key(client.id) {
                                            DevicesScreen(
                                                client = client.name,
                                                load = { repository.devices(client.id) },
                                                revoke = { repository.revokeDevice(client.id, it) },
                                                confirm = { title, subtitle, done ->
                                                    BiometricGate.confirm(activity, title, subtitle, done)
                                                },
                                                onRevokedSelf = {
                                                    page = "clients"
                                                    scope.launch {
                                                        snackbar.showSnackbar(
                                                            "This phone was revoked on ${client.name}. Pair it again to keep reading usage."
                                                        )
                                                    }
                                                },
                                                now = now,
                                                selectedId = deviceSelection,
                                                onSelect = { deviceSelection = it },
                                            )
                                        }
                                }
                                shown == "display" -> AppearanceScreen(state.preferences) { model.savePreferences(it) }
                                shown == "about" -> AboutScreen()
                                shown == "providers" ->
                                    ProvidersScreen(state, { page = it }, { prefs -> model.savePreferences(prefs) })
                                shown == "alerts" -> AlertsScreen(state, { page = it }, { permission() })
                                shown.startsWith("provider:") ->
                                    ProviderSettingsScreen(
                                        shown.substringAfter(':'),
                                        state,
                                        { page = it },
                                        { prefs -> model.savePreferences(prefs) },
                                    )
                                shown.startsWith("alerts:") || shown.startsWith("provider-alerts:") ->
                                    ProviderAlertsScreen(
                                        shown.substringAfter(':'),
                                        state,
                                        { prefs -> model.savePreferences(prefs) },
                                        { permission() },
                                    )
                                else ->
                                    SetupScreen(
                                        scan = { scanPairingCode(context, { pairLink = it }) { scope.launch { snackbar.showSnackbar(it) } } },
                                        paste = { pairLink = "" },
                                        tryDemo = startDemo,
                                    )
                            }
                            }
                        }
                    }
                }
                }
            }
        }
        }
        pairLink?.let { initial ->
            PairingDialog(
                initial,
                pairing.busy,
                state.clients.firstOrNull { it.id == ownerFor },
                {
                    if (!pairing.busy) {
                        model.clearPairing()
                        pairLink = null
                        ownerFor = null
                    }
                },
                { raw -> model.pair(raw, replaceId, ownerFor) },
                pairing.error,
                model::clearPairing,
            )
        }
        val offered = updates.available
        if (updateSheet && offered != null)
            BrandSheet(
                onDismiss = {
                    updateSheet = false
                    updater.dismissFailure()
                }
            ) { close ->
                UpdateSheet(
                    offered,
                    com.sahil.meterkat.BuildConfig.VERSION_NAME,
                    updates.phase,
                    onUpdate = { startUpdate() },
                    onCancel = { updater.cancel() },
                    onLater = {
                        updater.later()
                        close()
                    },
                )
            }
        if (addingProvider)
            BrandSheet(onDismiss = { addingProvider = false }) { close ->
                AddProviderSheet(state, close) { model.savePreferences(ProviderList.set(it, true, state.preferences)) }
            }
        if (selected != null && detailWindow != null)
            selected.windows
                .firstOrNull { it.id == detailWindow }
                ?.let { window ->
                    BrandSheet(onDismiss = { detailWindow = null }) { close ->
                        WindowDetails(selected, window, state.preferences, state.history, now, demo, close)
                    }
                }
        visible
            .firstOrNull { it.identityKey == costsFor }
            ?.let { provider ->
                BrandSheet(onDismiss = { costsFor = null }) { close -> ApiCostSheet(provider, close) }
            }
    }
}

private tailrec fun android.content.Context.findFragmentActivity(): androidx.fragment.app.FragmentActivity? =
    when (this) {
        is androidx.fragment.app.FragmentActivity -> this
        is android.content.ContextWrapper -> baseContext.findFragmentActivity()
        else -> null
    }

@Composable
private fun navItemColors() =
    NavigationBarItemDefaults.colors(
        selectedIconColor = MaterialTheme.meterkat.onAmber,
        selectedTextColor = MaterialTheme.meterkat.ink,
        unselectedIconColor = MaterialTheme.meterkat.inkSecondary,
        unselectedTextColor = MaterialTheme.meterkat.inkSecondary,
        indicatorColor = MaterialTheme.meterkat.amber,
    )

@Composable
private fun railItemColors() =
    NavigationRailItemDefaults.colors(
        selectedIconColor = MaterialTheme.meterkat.onAmber,
        selectedTextColor = MaterialTheme.meterkat.ink,
        unselectedIconColor = MaterialTheme.meterkat.inkSecondary,
        unselectedTextColor = MaterialTheme.meterkat.inkSecondary,
        indicatorColor = MaterialTheme.meterkat.amber,
    )

@Composable
private fun MainNavigation(page: String, select: (String) -> Unit) {
    var hover by remember { mutableStateOf<Int?>(null) }
    var width by remember { mutableStateOf(0) }
    val rtl = androidx.compose.ui.platform.LocalLayoutDirection.current == androidx.compose.ui.unit.LayoutDirection.Rtl
    val focused = hover?.let { if (it == 0) "usage" else "settings" } ?: page
    Column {
        HorizontalDivider(color = MaterialTheme.meterkat.divider)
        NavigationBar(modifier = Modifier.onSizeChanged { width = it.width }.barSlide(
            item = { x -> if (width > 0 && x >= 0 && x < width) {
                val physical = if (x < width / 2f) 0 else 1
                if (rtl) 1 - physical else physical
            } else null },
            preview = { hover = it }, select = { select(if (it == 0) "usage" else "settings") }),
            containerColor = MaterialTheme.meterkat.navBar, tonalElevation = 0.dp) {
            NavigationBarItem(
                focused == "usage",
                { select("usage") },
                { Icon(Icons.Default.Speed, null) },
                label = { Text("Usage") },
                colors = navItemColors(),
            )
            NavigationBarItem(
                focused != "usage",
                { select("settings") },
                { Icon(Icons.Default.Settings, null) },
                label = { Text("Settings") },
                colors = navItemColors(),
            )
        }
    }
}

/** Native Material top app bar keeps platform navigation and accessibility. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun PageHeader(
    title: String,
    back: (() -> Unit)?,
    add: (() -> Unit)? = null,
    addLabel: String = "",
    actions: @Composable () -> Unit = {},
) {
    TopAppBar(
        title = { Text(title, Modifier.semantics { heading() }, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        navigationIcon = {
            if (back != null) IconButton(onClick = back) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back")
            }
        },
        actions = {
            actions()
            if (add != null) IconButton(onClick = add) {
                Icon(Icons.Default.Add, addLabel)
            }
        },
        colors = TopAppBarDefaults.topAppBarColors(
            containerColor = MaterialTheme.meterkat.ground,
            titleContentColor = MaterialTheme.meterkat.ink,
            navigationIconContentColor = MaterialTheme.meterkat.amber,
            actionIconContentColor = MaterialTheme.meterkat.amber,
        ),
    )
}

/**
 * Usage: the header, the next-limit notice, one provider's graphs and the footer scroll; the
 * provider selector stays pinned under them on a solid ground.
 */
@Composable
internal fun UsagePage(
    state: MeterkatState,
    demo: Boolean,
    now: Instant,
    visible: List<ProviderUsage>,
    selected: ProviderUsage?,
    selection: String,
    banner: com.sahil.meterkat.domain.AvailableUpdate?,
    updatePhase: com.sahil.meterkat.update.UpdatePhase,
    openUpdate: () -> Unit,
    onSelect: (String) -> Unit,
    onOpenWindow: (providerKey: String, windowId: String) -> Unit,
    onOpenCosts: (providerKey: String) -> Unit,
    refresh: () -> Unit,
    exitDemo: () -> Unit,
) {
    val next = remember(visible, state.history, now) { UsageOutlook.nextLimit(visible, state.history, now) }
    Column(Modifier.fillMaxSize()) {
        LazyColumn(
            Modifier.weight(1f).fillMaxWidth(),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(24.dp),
        ) {
            item { UsageHeader(selected, visible, now, state.loading, refresh) }
            if (demo) item { SampleDataLine(exitDemo) }
            banner?.let { item { UpdateBanner(it, updatePhase, openUpdate) } }
            if (state.error != null && !demo)
                item {
                    OfflineNote(
                        state.error.orEmpty(),
                        state.generatedAt,
                        now,
                        rejected = state.clients.isNotEmpty() && state.clients.all { isRejectedNow(it) },
                    )
                }
            next?.let { n ->
                item { NextLimitNotice(n, now) { onOpenWindow(n.provider.identityKey, n.window.id) } }
            }
            if (selected != null) {
                item(key = selected.identityKey) {
                    ProviderPage(
                        selected,
                        state.preferences,
                        now,
                        state.history,
                        state.generatedAt,
                        select = { onOpenWindow(selected.identityKey, it.id) },
                        openCosts = { onOpenCosts(selected.identityKey) },
                    )
                }
            } else
                item {
                    Notice(
                        if (state.providers.isEmpty()) "Waiting for usage from your clients."
                        else if (selection.isNotEmpty()) "This account is unavailable. Choose another provider below."
                        else "All providers are hidden. Enable one in Settings."
                    )
                }
            item { ConnectionStatus(state, now, demo) }
        }
        if (visible.isNotEmpty()) ProviderSelector(visible, selected?.identityKey.orEmpty(), select = onSelect)
    }
}

/** Opens Google's QR scanner and passes the scanned text on. */
fun scanPairingCode(context: android.content.Context, found: (String) -> Unit, failed: (String) -> Unit) {
    GmsBarcodeScanning.getClient(
            context,
            GmsBarcodeScannerOptions.Builder()
                .setBarcodeFormats(Barcode.FORMAT_QR_CODE)
                .enableAutoZoom()
                .build(),
        )
        .startScan()
        .addOnSuccessListener { found(it.rawValue.orEmpty()) }
        .addOnFailureListener { failed("Scanner unavailable. Paste the pairing link instead.") }
}

/** "Pair your computer": what to install, how to get a pairing code, and how to scan it. */
@Composable
internal fun SetupScreen(scan: () -> Unit, paste: () -> Unit, tryDemo: (() -> Unit)?) {
    val colors = MaterialTheme.meterkat
    Column(Modifier.fillMaxSize()) {
        Column(
            Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(top = 8.dp, bottom = 16.dp),
            verticalArrangement = Arrangement.spacedBy(24.dp),
        ) {
            Box(Modifier.height(48.dp)) { GaugeMark(Modifier.size(72.dp)) }
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    "Pair your computer",
                    Modifier.semantics { heading() },
                    style = MaterialTheme.typography.headlineLarge,
                    color = colors.ink,
                )
                Text(
                    "Meterkat reads your Claude, ChatGPT, Copilot, Gemini, Cursor and other plan limits from a small companion on your Mac or Linux machine.",
                    style = MaterialTheme.typography.bodyLarge,
                    color = colors.ink,
                )
            }
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                SectionTitle("1. Install the companion")
                androidx.compose.foundation.text.selection.SelectionContainer {
                    Text(
                        INSTALL_COMMAND,
                        style = MaterialTheme.typography.bodySmall,
                        fontFamily = FontFamily.Monospace,
                        color = colors.ink,
                    )
                }
            }
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                SectionTitle("2. Show the pairing code")
                Text(
                    buildAnnotatedString {
                        append("Run ")
                        withStyle(SpanStyle(fontFamily = FontFamily.Monospace)) { append("meterkat pair") }
                        append(", or open the Meterkat menu bar app on a Mac.")
                    },
                    style = MaterialTheme.typography.bodyLarge,
                    color = colors.ink,
                )
            }
        }
        Column(
            Modifier.fillMaxWidth().background(colors.ground).padding(horizontal = 16.dp).padding(top = 8.dp, bottom = 8.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            PrimaryButton("Scan pairing code", scan)
            tryDemo?.let { PlainAction("Try with sample data", it) }
            PlainAction("Paste pairing link", paste)
        }
    }
}

@Composable
internal fun PairingDialog(
    initial: String,
    busy: Boolean,
    ownerFor: ClientRecord?,
    dismiss: () -> Unit,
    connect: (String) -> Unit,
    failure: String? = null,
    clearFailure: () -> Unit = {},
) {
    var draft by rememberSaveable(initial) { mutableStateOf(initial) }
    var invalid by remember { mutableStateOf<String?>(null) }
    val error = invalid ?: failure
    val context = LocalContext.current
    val colors = MaterialTheme.meterkat
    val config = runCatching { PairingLinks.parse(draft) }.getOrNull()
    BrandSheet(onDismiss = dismiss, dismissible = !busy) { close ->
        SheetFrame(footer = {
            PrimaryButton(if (busy) "Connecting…" else if (ownerFor == null) "Pair" else "Add owner access", {
                try {
                    PairingLinks.parse(draft)
                    invalid = null
                    connect(draft)
                }
                catch (e: Exception) { invalid = e.message }
            }, enabled = !busy && draft.isNotBlank())
            PlainAction("Cancel", close, enabled = !busy)
        }) {
            Text(if (ownerFor == null) "Pair a client" else "Get owner access", style = MaterialTheme.typography.headlineLarge)
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(
                    if (ownerFor == null) "Paste or scan the Meterkat link from your companion."
                    else
                        "Owner access lets this phone list and revoke the devices paired with ${ownerFor.name}. Run meterkat pair --owner on that computer, then paste or scan the link it shows. The link works once, for five minutes."
                )
                MeterkatTextField(
                    draft,
                    {
                        draft = it
                        invalid = null
                        clearFailure()
                    },
                    "Meterkat pairing link",
                    isError = error != null,
                    errorMessage = error,
                    enabled = !busy,
                )
                config?.let {
                    MetaText(
                        "${it.name ?: "Client"} · ${it.routes.joinToString { r -> Uri.parse(r.baseURL).host.orEmpty() }}",
                        color = colors.ink,
                    )
                }
                PlainAction(
                    "Scan QR code",
                    {
                        scanPairingCode(context, {
                            draft = it
                            invalid = null
                            clearFailure()
                        }) { invalid = it }
                    },
                    enabled = !busy,
                    modifier = Modifier.offset(x = (-12).dp),
                )
                if (busy) LinearProgressIndicator(Modifier.fillMaxWidth(), color = colors.ink, trackColor = colors.inkFaint)
            }
        }
    }
}
