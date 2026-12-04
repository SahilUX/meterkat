@file:OptIn(androidx.compose.animation.core.ExperimentalTransitionApi::class)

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
import androidx.compose.ui.semantics.contentDescription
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
import com.sahil.meterkat.widget.AllLimitsReceiver
import com.sahil.meterkat.widget.ProviderLimitsReceiver
import com.sahil.meterkat.widget.SingleLimitReceiver
import com.sahil.meterkat.widget.UsageOverviewReceiver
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
) {
    val context = LocalContext.current
    val steps = remember { onboardingSteps(Build.VERSION.SDK_INT) }
    var stepName by rememberSaveable { mutableStateOf(OnboardingStep.Welcome.name) }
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
                            OnboardingStep.Pair ->
                                PairStep(
                                    state,
                                    routeStatus,
                                    scan,
                                    paste,
                                    tryDemo,
                                    retry = { retry++ },
                                )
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
                            OnboardingStep.Widgets -> WidgetsStep()
                        }
                    }
                }
            }
            OnboardingFooter(
                primary = primaryTitle(step, notifications),
                primaryEnabled = primaryEnabled(step, paired),
                secondary = secondaryTitle(step, paired, notifications),
                onPrimary = {
                    when {
                        step == OnboardingStep.Notifications &&
                            notifications == NotificationStatus.NotDetermined -> requestNotifications()
                        step == OnboardingStep.Widgets -> finish()
                        else -> next()
                    }
                },
                onSecondary = ::next,
            )
        }
    }
}

// region Chrome

@Composable
private fun OnboardingHeader(steps: List<OnboardingStep>, current: OnboardingStep, back: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 8.dp).height(56.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(48.dp), contentAlignment = Alignment.Center) {
            if (steps.before(current) != null)
                IconButton(onClick = back) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back") }
        }
        Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
            PageDots(steps, current)
        }
        Spacer(Modifier.size(48.dp))
    }
}

/** One capsule per step: the current one is long, the ones already reached are coral. */
@Composable
private fun PageDots(steps: List<OnboardingStep>, current: OnboardingStep) {
    val position = steps.indexOf(current)
    Row(
        Modifier.semantics { contentDescription = "Step ${position + 1} of ${steps.size}" },
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        steps.forEachIndexed { index, _ ->
            val width by animateDpAsState(if (index == position) 24.dp else 8.dp, tween(300), label = "dot")
            Box(
                Modifier.height(8.dp)
                    .width(width)
                    .clip(CircleShape)
                    .background(
                        if (index <= position) Coral else MaterialTheme.colorScheme.outlineVariant
                    )
            )
        }
    }
}

@Composable
private fun OnboardingFooter(
    primary: String,
    primaryEnabled: Boolean,
    secondary: String?,
    onPrimary: () -> Unit,
    onSecondary: () -> Unit,
) {
    Column(
        Modifier.fillMaxWidth().padding(horizontal = 24.dp).padding(top = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(Modifier.widthIn(max = 520.dp)) {
            Button(
                onClick = onPrimary,
                Modifier.fillMaxWidth().heightIn(min = 56.dp),
                enabled = primaryEnabled,
                shape = CircleShape,
            ) {
                Text(primary, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
            }
        }
        if (secondary != null)
            TextButton(onClick = onSecondary, Modifier.heightIn(min = 48.dp)) {
                Text(
                    secondary,
                    style = MaterialTheme.typography.bodyLarge,
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.meterkat.accentText,
                )
            }
        else Spacer(Modifier.height(48.dp))
    }
}

// endregion

// region Steps

@Composable
private fun WelcomeStep() {
    HeroRings(Modifier.padding(top = 8.dp))
    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(
            "Meterkat",
            style = MaterialTheme.typography.displaySmall,
            fontWeight = FontWeight.Bold,
            textAlign = TextAlign.Center,
        )
        Text(
            "Your Claude, OpenAI, Copilot, Gemini, Cursor and other AI plan limits, on your Android phone.",
            style = MaterialTheme.typography.titleMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
        )
    }
    Column(Modifier.padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
        FeatureRow(
            Icons.Default.Widgets,
            providerColor("claude"),
            "Widgets for every limit",
            "5-hour, weekly, monthly, daily and Fable limits on your home screen.",
        )
        FeatureRow(
            Icons.Default.Autorenew,
            providerColor("openai"),
            "Reset alerts",
            "Know the moment a limit you've used refreshes.",
        )
        FeatureRow(
            Icons.Default.Speed,
            Color(0xFFFF9500),
            "Nearing-limit alerts",
            "A heads-up when usage reaches the level you set for each provider.",
        )
    }
}

@Composable
private fun CompanionStep() {
    StepHeader(
        Icons.Default.Computer,
        "Install the companion",
        "Your usage comes from a small companion on your Mac or Linux machine, using the logins already there for Claude Code, Codex, OpenCode, GitHub Copilot, Gemini CLI, Cursor, Kimi Code, MiniMax and Alibaba Model Studio (and OpenRouter, Z.ai, DeepSeek, or Token Harbor API keys, if you add them). Your provider tokens never leave the computer.",
    )
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text("On that computer, run:", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Medium)
        CommandBox(INSTALL_COMMAND)
        Text(
            "Then show the pairing code:",
            Modifier.padding(top = 6.dp),
            style = MaterialTheme.typography.titleSmall,
            fontWeight = FontWeight.Medium,
        )
        CommandBox("meterkat pair")
    }
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.Top) {
        Icon(
            Icons.Default.DesktopMac,
            null,
            Modifier.size(18.dp),
            tint = MaterialTheme.meterkat.accentText,
        )
        Text(
            "On a Mac, the Meterkat menu bar app shows your pairing QR code.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

@Composable
private fun PairStep(
    state: MeterkatState,
    routeStatus: Map<String, RouteStatus>,
    scan: () -> Unit,
    paste: () -> Unit,
    tryDemo: (() -> Unit)?,
    retry: () -> Unit,
) {
    StepHeader(
        Icons.Default.QrCodeScanner,
        "Pair with your computer",
        "Scan the QR code from the menu bar app or `meterkat pair`, or paste the pairing link.",
    )
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
        Button(
            onClick = scan,
            Modifier.fillMaxWidth().heightIn(min = 56.dp),
            shape = CircleShape,
        ) {
            Icon(Icons.Default.QrCodeScanner, null)
            Spacer(Modifier.width(10.dp))
            Text("Scan pairing code", fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
        }
        tryDemo?.let {
            OutlinedButton(
                onClick = it,
                Modifier.fillMaxWidth().padding(top = 8.dp).heightIn(min = 56.dp),
                shape = CircleShape,
                border = androidx.compose.foundation.BorderStroke(
                    1.dp,
                    MaterialTheme.meterkat.accentText.copy(alpha = .5f),
                ),
            ) {
                Icon(Icons.Default.Visibility, null, tint = MaterialTheme.meterkat.accentText)
                Spacer(Modifier.width(10.dp))
                Text(
                    "Try with sample data",
                    fontSize = 17.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.meterkat.accentText,
                )
            }
        }
        TextButton(onClick = paste, Modifier.heightIn(min = 48.dp)) {
            Text(
                "Paste pairing link",
                style = MaterialTheme.typography.bodyLarge,
                fontWeight = FontWeight.SemiBold,
                color = MaterialTheme.meterkat.accentText,
            )
        }
    }
    state.clients.forEach { PairedClient(it, routeStatus, retry) }
    Text(
        richText("**Local network** is used at home. **Remote** (e.g. Tailscale) works anywhere else. Both are optional, but at least one is needed."),
        Modifier.fillMaxWidth(),
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
}

/** What the Pair step shows for one paired client: each route and whether it answered. */
@Composable
private fun PairedClient(client: ClientRecord, routeStatus: Map<String, RouteStatus>, retry: () -> Unit) {
    val statuses = client.routes.map { routeStatus["${client.id}|${it.baseURL}"] ?: RouteStatus.Checking }
    val connected = statuses.any { it == RouteStatus.Connected }
    val checking = statuses.any { it == RouteStatus.Checking }
    Card(
        Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(20.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
    ) {
        Column(Modifier.padding(horizontal = 16.dp, vertical = 14.dp)) {
            if (connected)
                Row(
                    Modifier.padding(bottom = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Icon(Icons.Default.Verified, null, Modifier.size(20.dp), tint = MaterialTheme.meterkat.ok)
                    Text(
                        "Paired with ${client.snapshot?.host ?: client.name}",
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.SemiBold,
                        color = MaterialTheme.meterkat.ok,
                    )
                }
            client.routes.forEachIndexed { index, route ->
                if (index > 0) HorizontalDivider(Modifier.padding(start = 36.dp), color = MaterialTheme.meterkat.divider)
                RouteRow(route, statuses[index])
            }
            if (statuses.any { it is RouteStatus.Failed } && !checking)
                TextButton(onClick = retry, Modifier.padding(top = 4.dp)) {
                    Icon(Icons.Default.Refresh, null, Modifier.size(18.dp))
                    Spacer(Modifier.width(6.dp))
                    Text("Try again", fontWeight = FontWeight.Medium)
                }
        }
    }
}

@Composable
private fun RouteRow(route: CompanionRoute, status: RouteStatus) {
    Row(
        Modifier.fillMaxWidth().padding(vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Icon(
            if (route.kind == "local") Icons.Default.Wifi else Icons.Default.Public,
            null,
            Modifier.size(24.dp),
            tint = MaterialTheme.meterkat.accentText,
        )
        Column(Modifier.weight(1f)) {
            Text(
                if (route.kind == "local") "Local network" else "Remote",
                style = MaterialTheme.typography.bodyMedium,
                fontWeight = FontWeight.Medium,
            )
            Text(
                route.baseURL,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.MiddleEllipsis,
            )
        }
        when (status) {
            RouteStatus.Checking -> CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
            RouteStatus.Connected ->
                StatusLabel(Icons.Default.CheckCircle, "Connected", MaterialTheme.meterkat.ok)
            is RouteStatus.Failed ->
                StatusLabel(Icons.Default.Cancel, status.reason, MaterialTheme.colorScheme.error)
        }
    }
}

@Composable
private fun StatusLabel(icon: ImageVector, text: String, color: Color) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        Icon(icon, null, Modifier.size(16.dp), tint = color)
        Text(
            text,
            style = MaterialTheme.typography.labelMedium,
            fontWeight = FontWeight.SemiBold,
            color = color,
            maxLines = 2,
            textAlign = TextAlign.End,
        )
    }
}

@Composable
private fun NotificationsStep(status: NotificationStatus) {
    val context = LocalContext.current
    StepHeader(
        Icons.Default.NotificationsActive,
        "Stay ahead of your limits",
        "Meterkat can tell you when it's worth getting back to work, and before you run out.",
    )
    Column(verticalArrangement = Arrangement.spacedBy(20.dp)) {
        FeatureRow(
            Icons.Default.Autorenew,
            providerColor("openai"),
            "Reset alerts",
            "A notification when a 5-hour, daily, weekly or monthly limit you've used refreshes.",
        )
        FeatureRow(
            Icons.Default.Warning,
            Color(0xFFFF9500),
            "Nearing-limit alerts",
            "A heads-up when usage reaches a level you choose, like 80%.",
        )
    }
    when (status) {
        NotificationStatus.Allowed ->
            StatusLabel(Icons.Default.CheckCircle, "Notifications allowed", MaterialTheme.meterkat.ok)
        NotificationStatus.Denied ->
            Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                StatusLabel(
                    Icons.Default.Cancel,
                    "Notifications are off for Meterkat",
                    MaterialTheme.colorScheme.error,
                )
                OutlinedButton(
                    onClick = {
                        context.startActivity(
                            Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, context.packageName)
                        )
                    }
                ) {
                    Text("Open Settings")
                }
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
    StepHeader(
        Icons.Default.Tune,
        "Providers & alerts",
        "Choose what to track and when to hear about it. You can change these any time in Settings.",
    )
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        signedIn.forEach { id -> ProviderAlertCard(id, state, ::update, askForNotifications) }
    }
    if (others.isNotEmpty()) NotSignedInList(others, state, ::update)
}

/** One provider's switch, limit alert and reset alerts. */
@Composable
private fun ProviderAlertCard(
    id: String,
    state: MeterkatState,
    update: (String, (ProviderPreferences) -> ProviderPreferences) -> Unit,
    askForNotifications: () -> Unit,
) {
    val prefs = state.preferences.providers[id] ?: ProviderPreferences()
    val name = providerNames[id] ?: id
    var threshold by remember(prefs.limitThreshold) { mutableFloatStateOf(prefs.limitThreshold.toFloat()) }
    Card(
        Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(20.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
    ) {
        Column(Modifier.padding(horizontal = 16.dp, vertical = 6.dp)) {
            Row(
                Modifier.fillMaxWidth().padding(vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                ProviderMark(id, 36)
                Column(Modifier.weight(1f)) {
                    Text(
                        name,
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.SemiBold,
                        color = providerTextColor(id),
                    )
                    if (hasUsage(state))
                        Text(
                            providerSummary(id, state),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                }
                MeterkatSwitch(
                    prefs.enabled,
                    { enabled -> update(id) { it.copy(enabled = enabled) } },
                    Modifier.semantics { contentDescription = "Show $name" },
                )
            }
            if (prefs.enabled) {
                HorizontalDivider(color = MaterialTheme.meterkat.divider)
                Row(
                    Modifier.fillMaxWidth().padding(vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Column(Modifier.weight(1f)) {
                        Text("Nearing-limit alert", style = MaterialTheme.typography.bodyLarge)
                        Text(
                            "Once per reset cycle, for each limit",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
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
                Column(Modifier.padding(bottom = 6.dp)) {
                    val remaining = state.preferences.remaining
                    val shown = if (remaining) 100.0 - threshold else threshold.toDouble()
                    Text(
                        "Warn at ${percent(shown)} ${if (remaining) "left" else "used"}",
                        style = MaterialTheme.typography.bodyMedium,
                        color =
                            if (prefs.limitAlerts) MaterialTheme.colorScheme.onSurface
                            else MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    Slider(
                        threshold,
                        { threshold = it },
                        valueRange = 50f..100f,
                        steps = 9,
                        onValueChangeFinished = {
                            update(id) { it.copy(limitThreshold = threshold.toDouble()) }
                        },
                        enabled = prefs.limitAlerts,
                        colors =
                            SliderDefaults.colors(
                                thumbColor = Coral,
                                activeTrackColor = Coral,
                            ),
                    )
                }
                val chips = resetChips(id)
                if (chips.isNotEmpty()) {
                    HorizontalDivider(color = MaterialTheme.meterkat.divider)
                    Column(Modifier.padding(vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(
                            "Reset alerts",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            chips.forEach { (window, title) ->
                                val selected = window in prefs.resetWindows
                                FilterChip(
                                    selected,
                                    {
                                        if (!selected) askForNotifications()
                                        update(id) {
                                            it.copy(
                                                resetWindows =
                                                    if (selected) it.resetWindows - window
                                                    else it.resetWindows + window
                                            )
                                        }
                                    },
                                    label = {
                                        Text(
                                            title,
                                            Modifier.fillMaxWidth(),
                                            textAlign = TextAlign.Center,
                                            fontWeight = FontWeight.SemiBold,
                                        )
                                    },
                                    Modifier.weight(1f),
                                    shape = CircleShape,
                                    colors =
                                        FilterChipDefaults.filterChipColors(
                                            containerColor = MaterialTheme.colorScheme.background,
                                            selectedContainerColor = Coral,
                                            selectedLabelColor = Color.White,
                                        ),
                                    border = null,
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

/** Providers the paired computer isn't signed in to: one short row each, with just the switch. */
@Composable
private fun NotSignedInList(
    ids: List<String>,
    state: MeterkatState,
    update: (String, (ProviderPreferences) -> ProviderPreferences) -> Unit,
) {
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(
            "Not signed in on your computer",
            Modifier.padding(start = 4.dp),
            style = MaterialTheme.typography.titleSmall,
            fontWeight = FontWeight.SemiBold,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Card(
            Modifier.fillMaxWidth(),
            shape = RoundedCornerShape(20.dp),
            colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
        ) {
            Column(Modifier.padding(horizontal = 16.dp, vertical = 2.dp)) {
                ids.forEachIndexed { index, id ->
                    val prefs = state.preferences.providers[id] ?: ProviderPreferences()
                    val name = providerNames[id] ?: id
                    if (index > 0) HorizontalDivider(Modifier.padding(start = 40.dp), color = MaterialTheme.meterkat.divider)
                    Row(
                        Modifier.fillMaxWidth().padding(vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        ProviderMark(id, 28)
                        Column(Modifier.weight(1f)) {
                            Text(name, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium)
                            providerDetail(id, state)?.let {
                                Text(
                                    it,
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                        }
                        MeterkatSwitch(
                            prefs.enabled,
                            { enabled -> update(id) { it.copy(enabled = enabled) } },
                            Modifier.semantics { contentDescription = "Show $name" },
                        )
                    }
                }
            }
        }
        Text(
            "Sign in on your computer and they'll report usage on the next refresh. Turn one on now to have it ready.",
            Modifier.padding(horizontal = 4.dp),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

/** One line under a signed-in provider's name, e.g. "Max plan". */
private fun providerSummary(id: String, state: MeterkatState): String {
    val usage = state.providers.firstOrNull { it.id == id && it.status != "not_signed_in" }
        ?: return "Not reported by companion"
    return when (usage.status) {
        "ok" -> usage.plan?.takeIf { it.isNotEmpty() }?.let { "${it.replaceFirstChar(Char::uppercase)} plan" } ?: "Signed in"
        "no_plan" -> "Signed in, no plan with limits"
        else -> usage.error ?: usage.status.replace('_', ' ').replaceFirstChar(Char::uppercase)
    }
}

/** Only what the heading doesn't say: that the computer doesn't report the provider at all. */
private fun providerDetail(id: String, state: MeterkatState): String? =
    if (hasUsage(state) && state.providers.none { it.id == id }) "Not reported by companion" else null

@Composable
private fun WidgetsStep() {
    val context = LocalContext.current
    val manager = remember { AppWidgetManager.getInstance(context) }
    // "Add" buttons only where the launcher can place a widget for us.
    val canPin = Build.VERSION.SDK_INT >= 26 && manager.isRequestPinAppWidgetSupported
    fun pin(receiver: Class<*>) {
        manager.requestPinAppWidget(ComponentName(context, receiver), null, null)
    }
    WidgetPreviews(Modifier.padding(top = 8.dp))
    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(
            "Add a widget",
            style = MaterialTheme.typography.headlineMedium,
            fontWeight = FontWeight.Bold,
            textAlign = TextAlign.Center,
        )
        Text(
            "Keep your limits one glance away.",
            style = MaterialTheme.typography.bodyLarge,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
        )
    }
    Column(verticalArrangement = Arrangement.spacedBy(20.dp)) {
        FeatureRow(
            Icons.Default.Smartphone,
            Color(0xFF007AFF),
            "Home screen",
            "Touch and hold an empty spot on the home screen → Widgets → Meterkat.",
        )
        FeatureRow(
            Icons.Default.Tune,
            Color(0xFF5856D6),
            "Make it yours",
            "Choose a provider and limit as you place a widget. Touch and hold it to resize or change it later.",
        )
    }
    Card(
        Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(20.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
    ) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Text("Four widgets", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            WidgetKindRow(
                "Usage Limit",
                "Pick a provider and one of its limits when you add it.",
                canPin,
            ) { pin(SingleLimitReceiver::class.java) }
            WidgetKindRow(
                "Provider Limits",
                "Every limit of one provider as bars. Pick the provider when you add it.",
                canPin,
            ) { pin(ProviderLimitsReceiver::class.java) }
            WidgetKindRow(
                "Usage Overview",
                "The providers you've turned on, side by side.",
                canPin,
            ) { pin(UsageOverviewReceiver::class.java) }
            WidgetKindRow("All Limits", "Every limit in one large widget.", canPin) {
                pin(AllLimitsReceiver::class.java)
            }
        }
    }
}

@Composable
private fun WidgetKindRow(name: String, detail: String, canPin: Boolean, add: () -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(name, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
            Text(
                detail,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        if (canPin)
            FilledTonalButton(
                onClick = add,
                contentPadding = PaddingValues(horizontal = 16.dp),
                modifier = Modifier.semantics { contentDescription = "Add $name widget" },
            ) {
                Text("Add", fontWeight = FontWeight.SemiBold)
            }
    }
}

// endregion

// region Building blocks

/** Scrollable, centred column shared by every step. */
@Composable
private fun StepScroll(content: @Composable ColumnScope.() -> Unit) {
    Column(
        Modifier.widthIn(max = 520.dp)
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 24.dp, vertical = 16.dp),
        verticalArrangement = Arrangement.spacedBy(24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        content = content,
    )
}

@Composable
private fun StepHeader(icon: ImageVector, title: String, subtitle: String) {
    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(
            Modifier.padding(top = 8.dp)
                .size(80.dp)
                .clip(RoundedCornerShape(26.dp))
                .background(MaterialTheme.colorScheme.primaryContainer),
            contentAlignment = Alignment.Center,
        ) {
            Icon(icon, null, Modifier.size(42.dp), tint = MaterialTheme.meterkat.accentText)
        }
        Text(
            title,
            style = MaterialTheme.typography.headlineMedium,
            fontWeight = FontWeight.Bold,
            textAlign = TextAlign.Center,
        )
        Text(
            richText(subtitle),
            style = MaterialTheme.typography.bodyLarge,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
        )
    }
}

@Composable
private fun FeatureRow(icon: ImageVector, tint: Color, title: String, detail: String) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.Top) {
        Icon(icon, null, Modifier.padding(top = 2.dp).size(32.dp), tint = tint)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            Text(
                detail,
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

/** A shell command, selectable, with a Copy button. */
@Composable
private fun CommandBox(command: String) {
    val clipboard = LocalClipboard.current
    val scope = rememberCoroutineScope()
    var copied by remember { mutableStateOf(false) }
    Column(
        Modifier.fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(MaterialTheme.colorScheme.surface)
            .padding(start = 14.dp, end = 6.dp, top = 12.dp, bottom = 2.dp)
    ) {
        androidx.compose.foundation.text.selection.SelectionContainer {
            Text(
                command,
                fontFamily = FontFamily.Monospace,
                fontSize = 13.sp,
                lineHeight = 18.sp,
                modifier = Modifier.padding(end = 8.dp),
            )
        }
        TextButton(
            onClick = {
                scope.launch {
                    clipboard.setClipEntry(ClipEntry(ClipData.newPlainText("Meterkat command", command)))
                    copied = true
                    kotlinx.coroutines.delay(1_500)
                    copied = false
                }
            },
            Modifier.align(Alignment.End),
        ) {
            Icon(
                if (copied) Icons.Default.Check else Icons.Default.ContentCopy,
                null,
                Modifier.size(16.dp),
                tint = MaterialTheme.meterkat.accentText,
            )
            Spacer(Modifier.width(6.dp))
            Text(
                if (copied) "Copied" else "Copy",
                fontWeight = FontWeight.SemiBold,
                color = MaterialTheme.meterkat.accentText,
            )
        }
    }
}

/** `code` in monospace and **bold**: all the formatting the step texts use. */
private fun richText(text: String) =
    buildAnnotatedString {
        var bold = false
        var code = false
        var index = 0
        while (index < text.length) {
            when {
                text.startsWith("**", index) -> {
                    bold = !bold
                    index += 2
                }
                text[index] == '`' -> {
                    code = !code
                    index++
                }
                else -> {
                    val end =
                        (index until text.length).firstOrNull { text[it] == '`' || text.startsWith("**", it) }
                            ?: text.length
                    val style =
                        SpanStyle(
                            fontWeight = if (bold) FontWeight.SemiBold else null,
                            fontFamily = if (code) FontFamily.Monospace else null,
                            fontSize = if (code) 15.sp else androidx.compose.ui.unit.TextUnit.Unspecified,
                        )
                    withStyle(style) { append(text.substring(index, end)) }
                    index = end
                }
            }
        }
    }

// endregion

// region Illustrations

/** Two concentric usage rings, Claude outside and OpenAI inside. */
@Composable
private fun HeroRings(modifier: Modifier = Modifier) {
    var filled by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { filled = true }
    val claude = providerColor("claude")
    val openai = providerColor("openai")
    val outer by animateFloatAsState(if (filled) .72f else 0f, tween(1100, delayMillis = 200), label = "outer")
    val inner by animateFloatAsState(if (filled) .45f else 0f, tween(1100, delayMillis = 200), label = "inner")
    Canvas(modifier.size(184.dp).clearAndSetSemantics {}) {
        drawCircle(Brush.linearGradient(listOf(claude.copy(alpha = .16f), openai.copy(alpha = .12f))))
        fun ring(tint: Color, value: Float, diameter: Float) {
            val stroke = 14.dp.toPx()
            val topLeft = Offset((size.width - diameter) / 2, (size.height - diameter) / 2)
            val box = Size(diameter, diameter)
            drawArc(tint.copy(alpha = .18f), 0f, 360f, false, topLeft, box, style = Stroke(stroke))
            drawArc(tint, -90f, 360f * value, false, topLeft, box, style = Stroke(stroke, cap = StrokeCap.Round))
        }
        ring(claude, outer, 136.dp.toPx())
        ring(openai, inner, 94.dp.toPx())
    }
}

/** The app's own widget previews: one wide, then the provider and all-limits ones. */
@Composable
private fun WidgetPreviews(modifier: Modifier = Modifier) {
    Column(
        modifier.fillMaxWidth().clearAndSetSemantics {},
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Image(
            painterResource(R.drawable.single_limit_widget_preview),
            null,
            Modifier.fillMaxWidth(.9f),
            contentScale = ContentScale.FillWidth,
        )
        Row(
            Modifier.fillMaxWidth().height(150.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterHorizontally),
        ) {
            Image(
                painterResource(R.drawable.provider_limits_widget_preview),
                null,
                Modifier.fillMaxHeight(),
                contentScale = ContentScale.FillHeight,
            )
            Image(
                painterResource(R.drawable.all_limits_widget_preview),
                null,
                Modifier.fillMaxHeight(),
                contentScale = ContentScale.FillHeight,
            )
        }
    }
}

// endregion
