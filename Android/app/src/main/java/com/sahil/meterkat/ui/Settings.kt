package com.sahil.meterkat.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.background
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.LinkOff
import androidx.compose.material.icons.filled.WarningAmber
import androidx.compose.material.icons.outlined.Computer
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.sahil.meterkat.BuildConfig
import com.sahil.meterkat.domain.About
import com.sahil.meterkat.domain.AlertSummary
import com.sahil.meterkat.domain.Reachability
import com.sahil.meterkat.domain.UpdateCopy
import com.sahil.meterkat.domain.reachability
import com.sahil.meterkat.domain.roleLabel
import com.sahil.meterkat.domain.systemLabel
import com.sahil.meterkat.model.*
import com.sahil.meterkat.update.UpdateState
import java.time.Instant

/** Settings in the spec's order: Connection, Providers and alerts (two subpages), Appearance, Platform, Help and About. */
@Composable
fun SettingsScreen(
    state: MeterkatState,
    navigate: (String) -> Unit,
    onExport: () -> Unit,
    update: (UsagePreferences) -> Unit,
    updates: UpdateState = UpdateState(),
    checkForUpdates: () -> Unit = {},
    openUpdate: () -> Unit = {},
    setAutoCheck: (Boolean) -> Unit = {},
    demo: Boolean = false,
    startDemo: (() -> Unit)? = null,
    exitDemo: () -> Unit = {},
) {
    val context = LocalContext.current
    val colors = MaterialTheme.meterkat
    LazyColumn(
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 32.dp),
        verticalArrangement = Arrangement.spacedBy(0.dp),
    ) {
        // Connection
        item { Section("Connection", first = true) }
        item {
            NavRow(
                "Clients",
                if (state.clients.isEmpty()) "No clients paired"
                else "${state.clients.size} paired · ${state.clients.first().name} is the default",
            ) { navigate("clients") }
        }

        // Providers and alerts
        item { Section("Providers and alerts") }
        item { NavRow("Providers", AlertSummary.providers(state.preferences)) { navigate("providers") } }
        item { NavRow("Alerts", AlertSummary.alerts(state.preferences, state.providers)) { navigate("alerts") } }

        // Appearance
        item { Section("Appearance") }
        item { NavRow("Appearance", if (state.preferences.remaining) "Remaining · System theme" else "Used · System theme") { navigate("display") } }

        // Platform
        item { Section("Platform") }
        item { TextRow("Version", "${BuildConfig.VERSION_NAME} beta") }
        updates.available?.let {
            item { SettingsRow(UpdateCopy.TITLE, "Version ${it.version}", openUpdate) }
        }
        item {
            SettingsRow(
                "Check for updates",
                if (updates.checking) "Checking…" else null,
                if (updates.checking) null else checkForUpdates,
                chevron = false,
            )
        }
        item { SwitchRow("Check for updates automatically", null, updates.autoCheck, setAutoCheck) }
        state.clients.firstOrNull()?.snapshot?.companionVersion?.let {
            item { TextRow("Companion", it) }
        }

        // Help and About
        item { Section("Help and About") }
        item { NavRow("Setup guide", null) { navigate("guide") } }
        if (demo) item { SettingsRow("Exit sample data", "Go back to your own numbers", exitDemo, chevron = false) }
        else startDemo?.let { item { SettingsRow("Try sample data", "Made-up numbers to look around with", it, chevron = false) } }
        item { SettingsRow("Share Meterkat skill", null, onExport, chevron = false) }
        item { SettingsRow("Privacy policy", null, { openAboutLink(context, About.PRIVACY) }, chevron = false) }
        item { SettingsRow("Send feedback", null, { openAboutLink(context, About.FEEDBACK) }, chevron = false) }
        item { NavRow("About Meterkat", null) { navigate("about") } }
        item {
            Text(
                "Meterkat reads usage summaries from your clients. Provider credentials stay there. This phone stores a pairing token for each client.",
                Modifier.padding(top = 24.dp),
                style = MaterialTheme.typography.bodySmall,
                color = colors.inkSecondary,
            )
        }
    }
}

@Composable
private fun Section(text: String, first: Boolean = false) {
    Text(
        text,
        Modifier.fillMaxWidth().padding(top = if (first) 8.dp else 32.dp, bottom = 8.dp).semantics { heading() },
        style = MaterialTheme.typography.titleLarge,
        color = MaterialTheme.meterkat.ink,
    )
}

@Composable
private fun Note(text: String) {
    MetaText(text, Modifier.padding(bottom = 4.dp))
}

@Composable
private fun SwitchRow(title: String, subtitle: String?, value: Boolean, change: (Boolean) -> Unit) {
    BrandSwitchRow(title, subtitle, value, change)
}

@Composable
private fun TextRow(title: String, value: String) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(vertical = 8.dp).semantics(mergeDescendants = true) {},
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(
            title,
            Modifier.weight(1f),
            style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Bold),
            color = MaterialTheme.meterkat.ink,
        )
        Text(value, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.meterkat.inkSecondary)
    }
}

@Composable
private fun NavRow(title: String, subtitle: String?, click: () -> Unit) = SettingsRow(title, subtitle, click)

/** A tappable row: a title, an optional line under it and a chevron when it opens another page. */
@Composable
private fun SettingsRow(title: String, subtitle: String?, click: (() -> Unit)?, chevron: Boolean = true) {
    BrandListRow(
        title,
        subtitle,
        onClick = click,
        trailing =
            if (chevron) {
                { Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, Modifier.size(20.dp), tint = MaterialTheme.meterkat.inkSecondary) }
            } else null,
    )
}

/** A provider with its status line and a switch that shows or hides it. */
@Composable
private fun ProviderRow(
    id: String,
    name: String,
    state: MeterkatState,
    open: () -> Unit,
    update: (UsagePreferences) -> Unit,
) {
    val prefs = state.preferences.providers[id] ?: ProviderPreferences()
    val provider = state.providers.firstOrNull { it.id == id }
    val problem = prefs.enabled && provider != null && provider.status != "ok" && provider.status != "no_plan"
    val status =
        when {
            !prefs.enabled -> "Off"
            provider == null -> "No usage reported"
            provider.status == "not_signed_in" -> "Not signed in on the companion machine"
            provider.status != "ok" && provider.status != "no_plan" ->
                provider.error ?: provider.status.replace('_', ' ').replaceFirstChar(Char::uppercase)
            else ->
                listOfNotNull(
                        provider.planLabel,
                        if (prefs.limitAlerts) "alert at ${prefs.limitThreshold.toInt()}%" else null,
                    )
                    .joinToString(" · ")
                    .ifEmpty { "Connected" }
        }
    BrandListRow(
        name,
        status,
        onClick = open,
        leading = { ProviderMark(id, 40) },
        trailing = {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                if (problem) Icon(Icons.Default.WarningAmber, null, Modifier.size(16.dp), tint = MaterialTheme.meterkat.ink)
                Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, Modifier.size(20.dp), tint = MaterialTheme.meterkat.inkSecondary)
            }
        },
    )
}

/** Clients: one row per paired client, each opening its own page, and the button to pair another. */
@Composable
fun ClientsScreen(state: MeterkatState, open: (String) -> Unit, now: Instant, pair: () -> Unit) {
    val colors = MaterialTheme.meterkat
    if (state.clients.isEmpty()) {
        ClientsEmpty(pair)
        return
    }
    Column(Modifier.fillMaxSize()) {
        LazyColumn(
            Modifier.weight(1f),
            contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = 8.dp, bottom = 16.dp),
        ) {
            state.clients.forEachIndexed { index, c ->
                item(key = c.id) {
                    val status = reachability(c)
                    val details =
                        listOfNotNull(
                            if (index == 0) "Default" else null,
                            "${status.label} · Updated ${age(c.snapshot?.generatedAt, now)}",
                        ).joinToString(" · ")
                    BrandListRow(
                        c.name,
                        details,
                        onClick = { open(c.id) },
                        leading = { ReachabilityMark(status) },
                        trailing = {
                            Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, Modifier.size(20.dp), tint = colors.inkSecondary)
                        },
                    )
                }
            }
        }

    }
}

/** One client: what it is, how it is reached, and what can be done with it. */
@Composable
fun ClientScreen(
    client: ClientRecord?,
    isDefault: Boolean,
    now: Instant,
    replace: (String) -> Unit,
    rename: (String, String) -> Unit,
    remove: (String) -> Unit,
    makeDefault: (String) -> Unit,
    probe: (String, CompanionRoute) -> Unit,
    openDevices: (String) -> Unit,
    getOwnerAccess: (String) -> Unit,
) {
    var renaming by rememberSaveable { mutableStateOf(false) }
    val colors = MaterialTheme.meterkat
    if (client == null) {
        Box(Modifier.padding(16.dp)) { Notice("This client is no longer paired.") }
        return
    }
    val c = client
    LazyColumn(
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 32.dp),
    ) {
        item {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(c.name, Modifier.weight(1f), style = MaterialTheme.typography.displayMedium, color = colors.ink)
                    EditIconButton("Rename ${c.name}") { renaming = true }
                }
                if (isDefault) MetaText("Default client")
                MachineSummary(c)
                c.error?.let { Notice(it, true) }
            }
        }
        item { Section("Connection") }
        c.routes.forEach { route ->
            item {
                Row(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(
                            if (route.kind == "local") "Local network" else "Remote",
                            style = MaterialTheme.typography.labelLarge,
                            color = colors.ink,
                        )
                        MetaText(route.baseURL)
                    }
                    PlainAction("Test", { probe(c.id, route) })
                }
            }
        }
        item { MetaText("Updated ${age(c.snapshot?.generatedAt, now)}", Modifier.padding(top = 4.dp)) }
        item { Section("Actions") }
        if (c.isOwner) item { NavRow("Devices", "See and revoke the phones that can read this client") { openDevices(c.id) } }
        else if (!c.authRejected) item { SettingsRow("Get owner access", null, { getOwnerAccess(c.id) }, chevron = false) }
        if (!isDefault) item { SettingsRow("Set as default", null, { makeDefault(c.id) }, chevron = false) }
        item { SettingsRow("Replace pairing", null, { replace(c.id) }, chevron = false) }
        item {
            Spacer(Modifier.height(40.dp))
            DestructiveAction(
                "Remove",
                c.name,
                "Its pairing and saved usage will be removed from this phone.",
                icon = Icons.Default.LinkOff,
            ) { remove(c.id) }
        }
    }
    if (renaming) {
        var name by rememberSaveable(c.id) { mutableStateOf(c.name) }
        MeterkatDialog(
            title = "Rename client",
            onDismiss = { renaming = false },
            confirmLabel = "Save",
            confirmEnabled = name.isNotBlank(),
            onConfirm = {
                rename(c.id, name)
                renaming = false
            },
        ) {
            MeterkatTextField(name, { name = it }, "Name", singleLine = true)
        }
    }
}

/** The 1f empty state: icon, title, one sentence, and the pinned pair action. The + stays in the top bar. */
@Composable
private fun ClientsEmpty(pair: () -> Unit) {
    val colors = MaterialTheme.meterkat
    Column(Modifier.fillMaxSize()) {
        Column(
            Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            Icon(Icons.Outlined.Computer, null, Modifier.size(64.dp), tint = colors.inkSecondary)
            Text(
                "No clients yet",
                Modifier.padding(top = 16.dp).semantics { heading() },
                style = MaterialTheme.typography.headlineMedium,
                color = colors.ink,
                textAlign = TextAlign.Center,
            )
            Text(
                "Pair a computer running the companion to see its usage here.",
                Modifier.padding(top = 8.dp),
                style = MaterialTheme.typography.bodyLarge,
                color = colors.inkSecondary,
                textAlign = TextAlign.Center,
            )
        }
        Box(Modifier.fillMaxWidth().background(colors.ground).padding(horizontal = 16.dp, vertical = 8.dp)) {
            PrimaryButton("Pair a client", pair)
        }
    }
}

/** An amber dot when the client answered, a warning icon when it didn't, nothing before a check. */
@Composable
private fun ReachabilityMark(status: Reachability) {
    val colors = MaterialTheme.meterkat
    when (status) {
        Reachability.Reachable -> Box(Modifier.size(8.dp).background(colors.amber, CircleShape))
        Reachability.Checking -> Unit
        else -> Icon(Icons.Default.WarningAmber, null, Modifier.size(16.dp), tint = colors.ink)
    }
}

/** OS, companion version, access level and whether the client answered last time. */
@Composable
private fun MachineSummary(c: ClientRecord) {
    val colors = MaterialTheme.meterkat
    val status = reachability(c)
    val details =
        listOfNotNull(
            systemLabel(c.platform, c.headless),
            (c.companionVersion ?: c.snapshot?.companionVersion)?.let { "Companion $it" },
            roleLabel(c.role),
        )
    if (details.isNotEmpty()) MetaText(details.joinToString(" · "))
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        ReachabilityMark(status)
        Text(status.label, style = MaterialTheme.typography.labelLarge, color = colors.ink)
    }
    if (!c.isOwner && !c.authRejected && c.snapshot != null)
        MetaText("Viewer access: this phone can read usage but can't manage devices.")
}


/** Providers: every provider with the switch that shows or hides it. Each opens its own page. */
@Composable
fun ProvidersScreen(state: MeterkatState, navigate: (String) -> Unit, update: (UsagePreferences) -> Unit) {
    LazyColumn(contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 32.dp)) {
        item { Note("Turn providers on or off. Turned-off providers are hidden from the app, widgets and alerts.") }
        providerNames.entries.forEach { (id, name) ->
            item(key = "provider-$id") { ProviderRow(id, name, state, { navigate("provider:$id") }, update) }
        }
    }
}

/** The provider's mark and name, then its account and any problem, at the top of its pages. */
@Composable
private fun ProviderHeader(id: String, state: MeterkatState) {
    val colors = MaterialTheme.meterkat
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            ProviderGlyph(id, 24)
            Text(providerNames[id] ?: id, style = MaterialTheme.typography.titleLarge, color = colors.ink)
        }
        state.providers.filter { it.id == id }.forEach {
            MetaText(it.account ?: it.name)
            if (it.status != "ok") MetaText(it.error ?: it.status.replace('_', ' '), color = colors.ink)
        }
    }
}

/** One provider: whether it shows, and while it does, the way to its alerts. */
@Composable
fun ProviderSettingsScreen(
    id: String,
    state: MeterkatState,
    navigate: (String) -> Unit,
    update: (UsagePreferences) -> Unit,
) {
    val prefs = AlertSummary.preferences(state.preferences, id)
    LazyColumn(
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 32.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        item { ProviderHeader(id, state) }
        item {
            SwitchRow(
                "Show ${providerNames[id] ?: id}",
                "Visible in the dashboard and widgets. Alerts are disabled when hidden.",
                prefs.enabled,
            ) { update(state.preferences.copy(providers = state.preferences.providers + (id to prefs.copy(enabled = it)))) }
        }
        if (prefs.enabled)
            item {
                NavRow("Alerts", AlertSummary.provider(id, state.preferences, state.providers)) { navigate("provider-alerts:$id") }
            }
    }
}

/** Alerts: Android's notification permission, then the alerts of every provider that is on. */
@Composable
fun AlertsScreen(state: MeterkatState, navigate: (String) -> Unit, onNotifications: () -> Unit) {
    val on = AlertSummary.enabled(state.preferences)
    LazyColumn(contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 32.dp)) {
        item {
            SettingsRow("Notifications", "Allow warnings and reset reminders in Android", onNotifications, chevron = false)
        }
        if (on.isEmpty())
            item { MetaText("No providers are on, so none send alerts. Turn them on under Providers.", Modifier.padding(top = 8.dp)) }
        else {
            on.forEach { id ->
                item(key = "alerts-$id") {
                    BrandListRow(
                        providerNames[id] ?: id,
                        AlertSummary.provider(id, state.preferences, state.providers),
                        onClick = { navigate("alerts:$id") },
                        leading = { ProviderMark(id, 40) },
                        trailing = {
                            Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, Modifier.size(20.dp), tint = MaterialTheme.meterkat.inkSecondary)
                        },
                    )
                }
            }
            item {
                MetaText("Turned-off providers send no alerts. Turn them on under Providers.", Modifier.padding(top = 8.dp))
            }
        }
    }
}

/** One provider's alerts: limit warnings with their threshold, and reset reminders per limit. */
@Composable
fun ProviderAlertsScreen(
    id: String,
    state: MeterkatState,
    update: (UsagePreferences) -> Unit,
    permission: () -> Unit,
) {
    val colors = MaterialTheme.meterkat
    val prefs = AlertSummary.preferences(state.preferences, id)
    fun save(value: ProviderPreferences) {
        update(state.preferences.copy(providers = state.preferences.providers + (id to value)))
    }
    val providers = state.providers.filter { it.id == id }
    val windows = AlertSummary.windows(id, state.providers)
    var threshold by remember(prefs.limitThreshold) { mutableFloatStateOf(prefs.limitThreshold.toFloat()) }
    LazyColumn(
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 32.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        item { ProviderHeader(id, state) }
        if (!prefs.enabled)
            item { MetaText("Alerts are off because ${providerNames[id] ?: id} is hidden. Turn it on under Providers.") }
        else {
            item {
                SwitchRow(
                    "Limit warnings",
                    "Once per limit cycle when usage crosses your threshold.",
                    prefs.limitAlerts,
                ) {
                    if (it) permission()
                    save(prefs.copy(limitAlerts = it))
                }
            }
            item {
                val remaining = state.preferences.remaining
                Column {
                    Text(
                        "Warn at ${percent(if (remaining) 100 - threshold.toDouble() else threshold.toDouble())} ${if (remaining) "left" else "used"}",
                        style = MaterialTheme.typography.bodyLarge,
                        color = if (prefs.limitAlerts) colors.ink else colors.inkSecondary,
                    )
                    Slider(
                        threshold,
                        { threshold = it },
                        valueRange = 50f..100f,
                        steps = 9,
                        onValueChangeFinished = { save(prefs.copy(limitThreshold = threshold.toDouble())) },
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
                }
            }
            item { Section("Reset reminders") }
            windows.forEach { window ->
                item {
                    SwitchRow(
                        providers.flatMap { it.windows }.firstOrNull { it.id == window }?.label
                            ?: window.replace('_', ' ').replaceFirstChar(Char::uppercase),
                        "Notify when a used limit resets.",
                        window in prefs.resetWindows,
                    ) { enabled ->
                        if (enabled) permission()
                        save(
                            prefs.copy(
                                resetWindows =
                                    if (enabled) prefs.resetWindows + window else prefs.resetWindows - window
                            )
                        )
                    }
                }
            }
            item {
                Box(Modifier.padding(top = 16.dp)) {
                    Notice("Android may delay background refresh and reset reminders to save battery. Warnings use fresh usage only.")
                }
            }
        }
    }
}

/** Appearance follows the system light/dark setting using the brand palette in both. */
@Composable
fun AppearanceScreen(preferences: UsagePreferences, update: (UsagePreferences) -> Unit) {
    val now = remember { Instant.now() }
    val sample = remember(now) { displaySample(now) }
    Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(24.dp)) {
        SectionTitle("Preview")
        WindowGraph(sample.first, sample.second, preferences, sample.third, null, now, select = null)
        SectionTitle("Show usage as")
        Segmented(listOf(false to "Used", true to "Remaining"), preferences.remaining, { update(preferences.copy(remaining = it)) })
        MetaText("Graphs and numbers show " + if (preferences.remaining) "what is left in each limit." else "how much of each limit you have used.")
        SectionTitle("Theme")
        MetaText("Follows your phone's light or dark appearance. Both use Meterkat's brand colours.")
        SectionTitle("Widgets")
        MetaText("Touch and hold the home screen, choose Widgets, then Meterkat. Choose a provider as you place one: its widget shows every limit that fits. Touch and hold it later to resize or change it.")
    }
}

/** The same five-hour sample used by the Apple display settings preview. */
internal fun displaySample(now: Instant): Triple<ProviderUsage, UsageWindow, UsageHistory> {
    val length = 5 * 3_600L
    val elapsed = 8_100L
    val window = UsageWindow("five_hour", "session", "5-hour", 32.0, now.plusSeconds(length - elapsed).toString(), length)
    val provider = ProviderUsage(id = "sample", name = "Sample", status = "ok")
    val shape = listOf(0.0, 0.05, 0.18, 0.3, 0.34, 0.5, 0.66, 0.72, 0.85, 1.0)
    val points = shape.mapIndexed { index, value ->
        listOf(now.epochSecond.toDouble() - elapsed + elapsed.toDouble() * index / (shape.size - 1), 32.0 * value)
    }
    val history = UsageHistory(now.toString(), listOf(UsageSeries(provider.identityKey, window.id, points = points)))
    return Triple(provider, window, history)
}
