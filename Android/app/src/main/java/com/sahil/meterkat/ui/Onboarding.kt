@file:OptIn(androidx.compose.animation.core.ExperimentalTransitionApi::class, androidx.compose.material3.ExperimentalMaterial3Api::class)

package com.sahil.meterkat.ui

import android.Manifest
import android.appwidget.AppWidgetManager
import android.content.ClipData
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.activity.compose.PredictiveBackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.SeekableTransitionState
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.rememberTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.clickable
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.ClipEntry
import androidx.compose.ui.platform.LocalClipboard
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import com.sahil.meterkat.R
import com.sahil.meterkat.data.routeFailureMessage
import com.sahil.meterkat.domain.*
import com.sahil.meterkat.model.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch

/** The install line from the README. */
internal const val INSTALL_COMMAND =
    "curl -fsSL https://raw.githubusercontent.com/SahilUX/meterkat/main/install.sh | sh"

/** How far one route of a client got when the Pair step tested it. */
private sealed interface RouteStatus {
    data object Checking : RouteStatus

    data object Connected : RouteStatus

    data class Failed(val reason: String) : RouteStatus
}

private fun notificationsAllowed(context: Context): Boolean =
    Build.VERSION.SDK_INT < NOTIFICATION_PERMISSION_SDK ||
        ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED

/**
 * First-run walkthrough, the same steps and words as the iPhone app: install the companion, pair
 * with it, allow notifications, pick providers and alerts, and learn about widgets. Steps move only
 * with the buttons and the back arrow (or the system back gesture, which follows the finger).
 *
 * [probe] tests one route of a client and throws when it can't be reached. [tryDemo] is null once
 * a client is paired. [finish] ends the walkthrough.
 */
@Composable
fun OnboardingScreen(
    state: MeterkatState,
    snackbar: SnackbarHostState,
    pairingLinkOpen: Boolean,
    probe: suspend (clientId: String, route: CompanionRoute) -> Unit,
    scan: () -> Unit,
    paste: () -> Unit,
    tryDemo: (() -> Unit)?,
    savePreferences: (UsagePreferences) -> Unit,
    notificationsGranted: () -> Unit,
    finish: () -> Unit,
    initialStep: OnboardingStep = OnboardingStep.Welcome,
) {
    val context = LocalContext.current
    val steps = remember { onboardingSteps(Build.VERSION.SDK_INT) }
    var stepName by rememberSaveable { mutableStateOf(initialStep.name) }
    val step = OnboardingStep.valueOf(stepName)
    var didPreset by rememberSaveable { mutableStateOf(false) }
    var notifications by remember {
        mutableStateOf(
            if (notificationsAllowed(context)) NotificationStatus.Allowed
            else NotificationStatus.NotDetermined
        )
    }
    val permission =
        rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
            notifications = if (granted) NotificationStatus.Allowed else NotificationStatus.Denied
            if (granted) notificationsGranted()
        }
    // Picks up a change made in the system settings.
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) {
        if (notificationsAllowed(context)) notifications = NotificationStatus.Allowed
    }

    // The step stack, like the app's page stack: `step` is the visible step and the transition
    // state follows it. A back gesture seeks the same transition by hand.
    val stepState = remember { SeekableTransitionState(step) }
    val transition = rememberTransition(stepState, label = "onboarding step")
    val slidePx =
        with(LocalDensity.current) { 30.dp.roundToPx() } *
            if (LocalLayoutDirection.current == LayoutDirection.Rtl) -1 else 1
    fun goTo(target: OnboardingStep) {
        stepName = target.name
    }
    LaunchedEffect(step) {
        if (stepState.currentState != step || stepState.targetState != step) stepState.animateTo(step)
    }
    PredictiveBackHandler(enabled = steps.before(step) != null) { progress ->
        val previous = steps.before(step) ?: return@PredictiveBackHandler
        try {
            progress.collect { stepState.seekTo(it.progress, previous) }
            stepState.animateTo(previous)
            stepName = previous.name
        } catch (e: CancellationException) {
            stepState.animateTo(stepState.currentState)
            throw e
        }
    }
    // A pairing link opened while onboarding is up (for example from the camera) belongs to the
    // Pair step.
    LaunchedEffect(pairingLinkOpen) {
        if (pairingLinkOpen && step.ordinal < OnboardingStep.Pair.ordinal) goTo(OnboardingStep.Pair)
    }

    // Testing every route of every paired client. It lives here, not in the Pair step, so the
    // results survive Back and Continue.
    val routeStatus = remember { mutableStateMapOf<String, RouteStatus>() }
    var retry by remember { mutableIntStateOf(0) }
    LaunchedEffect(state.clients.map { it.id to it.routes }, retry) {
        coroutineScope {
            state.clients.forEach { client ->
                client.routes.forEach { route ->
                    launch {
                        val key = "${client.id}|${route.baseURL}"
                        routeStatus[key] = RouteStatus.Checking
                        routeStatus[key] =
                            try {
                                probe(client.id, route)
                                RouteStatus.Connected
                            } catch (e: CancellationException) {
                                throw e
                            } catch (e: Exception) {
                                RouteStatus.Failed(routeFailureMessage(e))
                            }
                    }
                }
            }
        }
    }
    val paired =
        state.clients.any { client ->
            client.routes.any { routeStatus["${client.id}|${it.baseURL}"] == RouteStatus.Connected }
        }

    // Switches the providers to match the paired computer, once.
    LaunchedEffect(step, hasUsage(state)) {
        if (step == OnboardingStep.Providers && !didPreset) {
            presetProviders(state)?.let {
                didPreset = true
                savePreferences(it)
            }
        }
    }

    fun requestNotifications() {
        if (Build.VERSION.SDK_INT >= NOTIFICATION_PERMISSION_SDK)
            permission.launch(Manifest.permission.POST_NOTIFICATIONS)
    }

    fun next() {
        steps.after(step)?.let(::goTo)
    }

    val secondaries =
        buildList {
            when (step) {
                OnboardingStep.Welcome -> tryDemo?.let { add("Try with sample data" to it) }
                OnboardingStep.Pair ->
                    if (!paired) {
                        tryDemo?.let { add("Try with sample data" to it) }
                        add("Skip for now" to ::next)
                    }
                else -> secondaryTitle(step, paired, notifications)?.let { add(it to ::next) }
            }
        }
    Scaffold(
        containerColor = MaterialTheme.colorScheme.background,
        snackbarHost = { SnackbarHost(snackbar) },
    ) { padding ->
        Column(Modifier.padding(padding).fillMaxSize()) {
            OnboardingHeader(steps, step, back = { steps.before(step)?.let(::goTo) })
            transition.AnimatedContent(
                Modifier.weight(1f).fillMaxWidth(),
                transitionSpec = { sharedAxis(targetState.ordinal > initialState.ordinal, slidePx) },
                contentKey = { it },
            ) { shown ->
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
                    StepScroll {
                        when (shown) {
                            OnboardingStep.Welcome -> WelcomeStep()
                            OnboardingStep.Companion -> CompanionStep()
                            OnboardingStep.Pair -> PairStep(state, routeStatus, paired, paste, retry = { retry++ })
                            OnboardingStep.Notifications -> NotificationsStep(notifications)
                            OnboardingStep.Providers ->
                                ProvidersStep(
                                    state,
                                    savePreferences,
                                    askForNotifications = {
                                        if (notifications == NotificationStatus.NotDetermined)
                                            requestNotifications()
                                    },
                                )
                            OnboardingStep.Reading -> ReadingStep(state, paired)
                        }
                    }
                }
            }
            OnboardingFooter(
                primary = primaryTitle(step, notifications, paired),
                secondaries = secondaries,
                onPrimary = {
                    when {
                        step == OnboardingStep.Pair && !paired -> scan()
                        step == OnboardingStep.Notifications &&
                            notifications == NotificationStatus.NotDetermined -> requestNotifications()
                        step == OnboardingStep.Reading -> finish()
                        else -> next()
                    }
                },
            )
        }
    }
}

// region Chrome

@Composable
private fun OnboardingHeader(steps: List<OnboardingStep>, current: OnboardingStep, back: () -> Unit) {
    val colors = MaterialTheme.meterkat
    Box(Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = 4.dp), contentAlignment = Alignment.Center) {
        if (steps.before(current) != null)
            PlainAction("Back", back, Modifier.align(Alignment.CenterStart))
        MetaText(
            "Step ${steps.indexOf(current) + 1} of ${steps.size}",
            Modifier.align(Alignment.Center),
            color = colors.inkSecondary,
        )
    }
}

/** The pinned footer: one ink primary button, full width, and plain actions under it. */
@Composable
private fun OnboardingFooter(
    primary: String,
    secondaries: List<Pair<String, () -> Unit>>,
    onPrimary: () -> Unit,
) {
    Column(
        Modifier.fillMaxWidth().background(MaterialTheme.meterkat.ground).padding(horizontal = 16.dp).padding(top = 8.dp, bottom = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(Modifier.widthIn(max = 520.dp)) { PrimaryButton(primary, onPrimary) }
        secondaries.forEach { (title, action) -> PlainAction(title, action) }
    }
}

// endregion

// region Steps

@Composable
private fun WelcomeStep() {
    val colors = MaterialTheme.meterkat
    Box(Modifier.fillMaxWidth().height(104.dp).padding(top = 8.dp), contentAlignment = Alignment.TopCenter) { GaugeMark(Modifier.size(144.dp)) }
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text("Meterkat", Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineLarge, color = colors.ink)
        Text(
            "Your AI plan limits, one gauge for each window.",
            style = MaterialTheme.typography.titleLarge,
            color = colors.ink,
            textAlign = TextAlign.Center,
        )
    }
    Text(
        "Meterkat tracks Claude, ChatGPT Codex, Copilot, Gemini, Cursor and more, and forecasts when each limit will run out.",
        style = MaterialTheme.typography.bodyLarge,
        color = colors.ink,
    )
    StepSection("Where your data stays") {
        Text(
            "Your provider sign-ins stay on the computer running the companion. Meterkat on this phone only reads usage numbers from it, over your home network or Tailscale.",
            style = MaterialTheme.typography.bodyLarge,
            color = colors.ink,
        )
    }
}

@Composable
private fun CompanionStep() {
    val colors = MaterialTheme.meterkat
    StepTitle("Set up the companion")
    Text(
        "Your numbers come from a small companion on your Mac or Linux machine. It reads the sign-ins already there for Claude Code, Codex, OpenCode, GitHub Copilot, Gemini CLI, Antigravity CLI, Cursor, Kimi Code, MiniMax and Alibaba Model Studio (and OpenRouter, Z.ai, DeepSeek or Token Harbor API keys, if you add them). Your provider tokens never leave that computer.",
        style = MaterialTheme.typography.bodyLarge,
        color = colors.ink,
    )
    StepSection("On a Mac") {
        Text(
            "Install the Meterkat app. Its menu bar icon shows your pairing QR code.",
            style = MaterialTheme.typography.bodyLarge,
            color = colors.ink,
        )
    }
    StepSection("On Linux") {
        Text("Run this on the machine:", style = MaterialTheme.typography.bodyLarge, color = colors.ink)
        CommandBox(INSTALL_COMMAND)
        Text("Then show the pairing code:", style = MaterialTheme.typography.bodyLarge, color = colors.ink)
        CommandBox("meterkat pair")
    }
}

@Composable
private fun PairStep(
    state: MeterkatState,
    routeStatus: Map<String, RouteStatus>,
    paired: Boolean,
    paste: () -> Unit,
    retry: () -> Unit,
) {
    val colors = MaterialTheme.meterkat
    StepTitle("Pair with your computer")
    val host =
        state.clients.firstOrNull { c -> c.routes.any { routeStatus["${c.id}|${it.baseURL}"] == RouteStatus.Connected } }
            ?.let { it.snapshot?.host ?: it.name }
    Text(
        if (paired) "Paired with ${host ?: "your computer"}."
        else "Scan the QR code from the Meterkat menu bar app or meterkat pair, then confirm it here. You can also paste the pairing link.",
        style = MaterialTheme.typography.bodyLarge,
        color = colors.ink,
    )
    state.clients.forEach { PairedClient(it, routeStatus, retry) }
    PlainAction("Paste pairing link", paste, Modifier.offset(x = (-12).dp), underline = true)
    MetaText("Local network is used at home. Remote, such as Tailscale, works anywhere else. Both are optional, but at least one is needed.")
}

/** What the Pair step shows for one paired client: each route and whether it answered. */
@Composable
private fun PairedClient(client: ClientRecord, routeStatus: Map<String, RouteStatus>, retry: () -> Unit) {
    val colors = MaterialTheme.meterkat
    val statuses = client.routes.map { routeStatus["${client.id}|${it.baseURL}"] ?: RouteStatus.Checking }
    val connected = statuses.any { it == RouteStatus.Connected }
    val checking = statuses.any { it == RouteStatus.Checking }
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (connected)
            Row(
                Modifier.semantics(mergeDescendants = true) {},
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Box(Modifier.size(8.dp).background(colors.amber, CircleShape))
                Text("Connected to ${client.snapshot?.host ?: client.name}", style = MaterialTheme.typography.labelLarge, color = colors.ink)
            }
        client.routes.forEachIndexed { index, route -> RouteRow(route, statuses[index]) }
        if (statuses.any { it is RouteStatus.Failed } && !checking)
            PlainAction("Try again", retry, Modifier.offset(x = (-12).dp))
    }
}

@Composable
private fun RouteRow(route: CompanionRoute, status: RouteStatus) {
    val colors = MaterialTheme.meterkat
    Row(
        Modifier.fillMaxWidth().semantics(mergeDescendants = true) {},
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Icon(
            if (route.kind == "local") Icons.Default.Wifi else Icons.Default.Public,
            null,
            Modifier.size(24.dp),
            tint = colors.ink,
        )
        Column(Modifier.weight(1f)) {
            Text(
                if (route.kind == "local") "Local network" else "Remote",
                style = MaterialTheme.typography.labelLarge,
                color = colors.ink,
            )
            MetaText(route.baseURL, Modifier.fillMaxWidth())
        }
        when (status) {
            RouteStatus.Checking -> CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp, color = colors.ink)
            RouteStatus.Connected -> StatusLabel(Icons.Default.CheckCircle, "Connected")
            is RouteStatus.Failed -> StatusLabel(Icons.Default.ErrorOutline, status.reason)
        }
    }
}

/** Status is an icon plus words in ink, never colour alone. */
@Composable
private fun StatusLabel(icon: ImageVector, text: String) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        Icon(icon, null, Modifier.size(16.dp), tint = MaterialTheme.meterkat.ink)
        Text(text, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.meterkat.ink, maxLines = 2, textAlign = TextAlign.End)
    }
}

@Composable
private fun NotificationsStep(status: NotificationStatus) {
    val context = LocalContext.current
    val colors = MaterialTheme.meterkat
    StepTitle("Stay ahead of your limits")
    Text(
        "Meterkat can tell you when it's worth getting back to work, and before you run out.",
        style = MaterialTheme.typography.bodyLarge,
        color = colors.ink,
    )
    StepSection("Reset alerts") {
        Text(
            "A notification when a 5-hour, daily, weekly or monthly limit you've used refreshes.",
            style = MaterialTheme.typography.bodyLarge,
            color = colors.ink,
        )
    }
    StepSection("Nearing-limit alerts") {
        Text(
            "A heads-up when usage reaches a level you choose, like 80%.",
            style = MaterialTheme.typography.bodyLarge,
            color = colors.ink,
        )
    }
    when (status) {
        NotificationStatus.Allowed -> StatusLabel(Icons.Default.CheckCircle, "Notifications allowed")
        NotificationStatus.Denied ->
            Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                StatusLabel(Icons.Default.ErrorOutline, "Notifications are off for Meterkat")
                PlainAction(
                    "Open Settings",
                    {
                        context.startActivity(
                            Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, context.packageName)
                        )
                    },
                    Modifier.offset(x = (-12).dp),
                    underline = true,
                )
            }
        NotificationStatus.NotDetermined -> Unit
    }
}

@Composable
private fun ProvidersStep(
    state: MeterkatState,
    save: (UsagePreferences) -> Unit,
    askForNotifications: () -> Unit,
) {
    val (signedIn, others) = splitProviders(state)
    fun update(id: String, change: (ProviderPreferences) -> ProviderPreferences) {
        val current = state.preferences.providers[id] ?: ProviderPreferences()
        save(state.preferences.copy(providers = state.preferences.providers + (id to change(current))))
    }
    StepTitle("Providers and alerts")
    Text(
        "Choose what to track and when to hear about it. You can change these any time in Settings.",
        style = MaterialTheme.typography.bodyLarge,
        color = MaterialTheme.meterkat.ink,
    )
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(24.dp)) {
        signedIn.forEach { id -> ProviderAlerts(id, state, ::update, askForNotifications) }
    }
    if (others.isNotEmpty()) NotSignedInList(others, state, ::update)
}

/** One provider's switch, limit alert and reset alerts. */
@Composable
internal fun ProviderAlertOptions(
    id: String,
    state: MeterkatState,
    update: (String, (ProviderPreferences) -> ProviderPreferences) -> Unit,
    askForNotifications: () -> Unit,
) {
    val colors = MaterialTheme.meterkat
    val prefs = state.preferences.providers[id] ?: ProviderPreferences()
    val name = providerNames[id] ?: id
    var threshold by remember(prefs.limitThreshold) { mutableFloatStateOf(prefs.limitThreshold.toFloat()) }
    Column(Modifier.fillMaxWidth()) {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 56.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            ProviderMark(id, 40)
            Column(Modifier.weight(1f)) {
                Text(name, style = MaterialTheme.typography.titleMedium, color = colors.ink)
                if (hasUsage(state)) MetaText(providerSummary(id, state))
            }
            MeterkatSwitch(
                prefs.enabled,
                { enabled -> update(id) { it.copy(enabled = enabled) } },
                Modifier.semantics { contentDescription = "Show $name" },
            )
        }
        if (prefs.enabled) {
            Row(
                Modifier.fillMaxWidth().heightIn(min = 56.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Column(Modifier.weight(1f)) {
                    Text("Nearing-limit alert", style = MaterialTheme.typography.bodyLarge, color = colors.ink)
                    MetaText("Once per reset cycle, for each limit")
                }
                MeterkatSwitch(
                    prefs.limitAlerts,
                    { on ->
                        if (on) askForNotifications()
                        update(id) { it.copy(limitAlerts = on) }
                    },
                    Modifier.semantics { contentDescription = "Nearing-limit alert for $name" },
                )
            }
            val remaining = state.preferences.remaining
            val shown = if (remaining) 100.0 - threshold else threshold.toDouble()
            Text(
                "Warn at ${percent(shown)} ${if (remaining) "left" else "used"}",
                style = MaterialTheme.typography.bodyMedium,
                color = if (prefs.limitAlerts) colors.ink else colors.inkSecondary,
            )
            Slider(
                threshold,
                { threshold = it },
                valueRange = 50f..100f,
                steps = 9,
                onValueChangeFinished = { update(id) { it.copy(limitThreshold = threshold.toDouble()) } },
                enabled = prefs.limitAlerts,
                colors =
                    SliderDefaults.colors(
                        thumbColor = colors.ink,
                        activeTrackColor = colors.ink,
                        inactiveTrackColor = colors.inkFaint,
                        activeTickColor = colors.ground,
                        inactiveTickColor = colors.inkSecondary,
                        disabledThumbColor = colors.inkSecondary,
                        disabledActiveTrackColor = colors.inkSecondary,
                        disabledInactiveTrackColor = colors.inkFaint,
                    ),
            )
            val chips = resetChips(id)
            if (chips.isNotEmpty()) {
                MetaText("Reset alerts")
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    chips.forEach { (window, title) ->
                        val selected = window in prefs.resetWindows
                        ResetChip(title, selected, "$title reset alert for $name") {
                            if (!selected) askForNotifications()
                            update(id) {
                                it.copy(
                                    resetWindows =
                                        if (selected) it.resetWindows - window else it.resetWindows + window
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

/** A toggle: amber with ink text and a check when on, plain ink text with a plus when off. */
@Composable
private fun ResetChip(title: String, selected: Boolean, description: String, toggle: () -> Unit) {
    val colors = MaterialTheme.meterkat
    Row(
        Modifier.heightIn(min = 48.dp)
            .clip(RoundedCornerShape(12.dp))
            .background(if (selected) colors.amber else Color.Transparent)
            .toggleable(selected, role = Role.Checkbox, onValueChange = { toggle() })
            .padding(horizontal = 14.dp)
            .semantics { contentDescription = description },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Icon(
            if (selected) Icons.Default.Check else Icons.Default.Add,
            null,
            Modifier.size(16.dp),
            tint = if (selected) colors.onAmber else colors.ink,
        )
        Text(title, style = MaterialTheme.typography.labelLarge, color = if (selected) colors.onAmber else colors.ink)
    }
}

/** Providers the paired computer isn't signed in to: one short row each, with just the switch. */
@Composable
private fun NotSignedInList(
    ids: List<String>,
    state: MeterkatState,
    update: (String, (ProviderPreferences) -> ProviderPreferences) -> Unit,
) {
    val colors = MaterialTheme.meterkat
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        SectionTitle("Not signed in on your computer")
        ids.forEach { id -> ProviderAlerts(id, state, update, {}) }
        MetaText("Sign in on your computer and they'll report usage on the next refresh. Turn one on now to have it ready.")
    }
}

/** One line under a signed-in provider's name, e.g. "Max plan". */
private fun providerSummary(id: String, state: MeterkatState): String {
    val usage = state.providers.firstOrNull { it.id == id && it.status != "not_signed_in" }
        ?: return "Not reported by companion"
    return when (usage.status) {
        "ok" -> usage.planLabel?.let { "$it plan" } ?: "Signed in"
        "no_plan" -> "Signed in, no plan with limits"
        else -> usage.error ?: usage.status.replace('_', ' ').replaceFirstChar(Char::uppercase)
    }
}

/** Only what the heading doesn't say: that the computer doesn't report the provider at all. */
private fun providerDetail(id: String, state: MeterkatState): String? =
    if (hasUsage(state) && state.providers.none { it.id == id }) "Not reported by companion" else null

/** The first reading: the instrument with the paired computer's first numbers. */
@Composable
private fun ReadingStep(state: MeterkatState, paired: Boolean) {
    val colors = MaterialTheme.meterkat
    val now = remember { java.time.Instant.now() }
    StepTitle("Your first reading")
    val provider = state.providers.firstOrNull { it.status == "ok" && it.windows.isNotEmpty() && state.preferences.providers[it.id]?.enabled != false }
    when {
        provider != null ->
            Column(verticalArrangement = Arrangement.spacedBy(24.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    ProviderGlyph(provider.id, 20)
                    Text(provider.name, style = MaterialTheme.typography.titleLarge, color = colors.ink)
                }
                WindowGraph(provider, provider.windows.first(), state.preferences, state.history, state.generatedAt, now, select = null)
                UsageLegend()
                Text(
                    "That's one limit of one provider. Meterkat shows every limit your plans report, and warns you before one runs out.",
                    style = MaterialTheme.typography.bodyLarge,
                    color = colors.ink,
                )
            }
        paired ->
            Text(
                "Connected. Your first numbers arrive as soon as the companion has read your providers, usually within a minute.",
                style = MaterialTheme.typography.bodyLarge,
                color = colors.ink,
            )
        else ->
            Text(
                "No computer is paired yet. You can pair one any time in Settings. Until then Meterkat has nothing to show.",
                style = MaterialTheme.typography.bodyLarge,
                color = colors.ink,
            )
    }
    StepSection("Widgets") {
        Text(
            "To keep your limits one glance away, touch and hold an empty spot on the home screen, choose Widgets, then Meterkat.",
            style = MaterialTheme.typography.bodyLarge,
            color = colors.ink,
        )
    }
}

// endregion

// region Building blocks

/** Scrollable column shared by every step. */
@Composable
private fun StepScroll(content: @Composable ColumnScope.() -> Unit) {
    Column(
        Modifier.widthIn(max = 520.dp)
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp, vertical = 16.dp),
        verticalArrangement = Arrangement.spacedBy(24.dp),
        content = content,
    )
}

@Composable
private fun StepTitle(text: String) {
    Text(
        text,
        Modifier.semantics { heading() },
        style = MaterialTheme.typography.headlineLarge,
        color = MaterialTheme.meterkat.ink,
    )
}

@Composable
private fun StepSection(title: String, content: @Composable ColumnScope.() -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        SectionTitle(title)
        content()
    }
}

/** A shell command: selectable monospace text and a plain Copy action. No box. */
@Composable
private fun CommandBox(command: String) {
    val clipboard = LocalClipboard.current
    val scope = rememberCoroutineScope()
    var copied by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth()) {
        androidx.compose.foundation.text.selection.SelectionContainer {
            Text(
                command,
                style = MaterialTheme.typography.bodyMedium,
                fontFamily = FontFamily.Monospace,
                color = MaterialTheme.meterkat.ink,
            )
        }
        PlainAction(
            if (copied) "Copied" else "Copy",
            {
                scope.launch {
                    clipboard.setClipEntry(ClipEntry(ClipData.newPlainText("Meterkat command", command)))
                    copied = true
                    kotlinx.coroutines.delay(1_500)
                    copied = false
                }
            },
            Modifier.offset(x = (-12).dp),
            underline = true,
        )
    }
}

// endregion

/** Provider choices stay on their own sheet, leaving the onboarding list readable. */
@Composable
private fun ProviderAlerts(
    id: String,
    state: MeterkatState,
    update: (String, (ProviderPreferences) -> ProviderPreferences) -> Unit,
    askForNotifications: () -> Unit,
) {
    var opened by rememberSaveable { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth().clickable(role = Role.Button) { opened = true }.padding(vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(providerNames[id] ?: id, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.meterkat.ink)
        MetaText(if (state.preferences.providers[id]?.enabled == false) "Off" else "On")
        MetaText(providerSummary(id, state))
    }
    if (opened) ModalBottomSheet(onDismissRequest = { opened = false }, containerColor = MaterialTheme.meterkat.ground) {
        SheetBody({ opened = false }) { ProviderAlertOptions(id, state, update, askForNotifications) }
    }
}
