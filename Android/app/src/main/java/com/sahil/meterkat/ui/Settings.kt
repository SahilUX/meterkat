package com.sahil.meterkat.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.background
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.WarningAmber
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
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
        item {
            Column(Modifier.padding(vertical = 4.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("Show usage as", style = MaterialTheme.typography.labelLarge, color = colors.ink)
                Segmented(
                    listOf(false to "Used", true to "Remaining"),
                    state.preferences.remaining,
                    { update(state.preferences.copy(remaining = it)) },
                )
                MetaText(
                    if (state.preferences.remaining) "Graphs and numbers show what's left in each limit."
                    else "Graphs and numbers show how much of each limit you've used."
                )
            }
        }
        item {
            Column(Modifier.padding(vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text("Widgets", style = MaterialTheme.typography.labelLarge, color = colors.ink)
                MetaText(
                    "Touch and hold an empty spot on the home screen, choose Widgets, then Meterkat. Pick a provider and limit as you place one; touch and hold it later to resize or change it."
                )
            }
        }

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
    Row(
        Modifier.fillMaxWidth()
            .heightIn(min = 56.dp)
            .toggleable(value, role = Role.Switch, onValueChange = change)
            .padding(vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.meterkat.ink)
            subtitle?.let { MetaText(it) }
        }
        MeterkatSwitch(value, null)
    }
}

@Composable
private fun TextRow(title: String, value: String) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(vertical = 8.dp).semantics(mergeDescendants = true) {},
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(title, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.meterkat.ink)
        Text(value, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.meterkat.inkSecondary)
    }
}

@Composable
private fun NavRow(title: String, subtitle: String?, click: () -> Unit) = SettingsRow(title, subtitle, click)

/** A tappable row: a title, an optional line under it and a chevron when it opens another page. */
@Composable
private fun SettingsRow(title: String, subtitle: String?, click: (() -> Unit)?, chevron: Boolean = true) {
    val colors = MaterialTheme.meterkat
    Row(
        Modifier.fillMaxWidth()
            .heightIn(min = 56.dp)
            .then(if (click != null) Modifier.clickable(role = Role.Button, onClick = click) else Modifier)
            .padding(vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = MaterialTheme.typography.bodyLarge, color = colors.ink)
            subtitle?.let { MetaText(it) }
        }
        if (chevron) Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, Modifier.size(20.dp), tint = colors.ink)
    }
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
    Row(
        Modifier.fillMaxWidth().heightIn(min = 60.dp).clickable(role = Role.Button, onClick = open).padding(vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        ProviderMark(id, 40)
        Column(Modifier.weight(1f)) {
            Text(
                name,
                style = MaterialTheme.typography.bodyLarge,
                color = MaterialTheme.meterkat.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                if (problem)
                    Icon(Icons.Default.WarningAmber, null, Modifier.padding(top = 2.dp).size(16.dp), tint = MaterialTheme.meterkat.ink)
                MetaText(status, color = if (problem) MaterialTheme.meterkat.ink else MaterialTheme.meterkat.inkSecondary)
            }
        }
        MeterkatSwitch(
            prefs.enabled,
            { enabled ->
                update(state.preferences.copy(providers = state.preferences.providers + (id to prefs.copy(enabled = enabled))))
            },
            Modifier.semantics { contentDescription = "Show $name" },
        )
    }
}

/** Clients: one row per paired client, each opening its own page, and the button to pair another. */
@Composable
fun ClientsScreen(state: MeterkatState, add: () -> Unit, open: (String) -> Unit, now: Instant) {
    val colors = MaterialTheme.meterkat
    Column(Modifier.fillMaxSize()) {
        LazyColumn(
            Modifier.weight(1f),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 16.dp),
        ) {
            if (state.clients.isEmpty())
                item { Notice("No clients yet. Pair a computer running the companion.") }
            state.clients.forEachIndexed { index, c ->
                item(key = c.id) {
                    Row(
                        Modifier.fillMaxWidth()
                            .heightIn(min = 64.dp)
                            .clickable(role = Role.Button) { open(c.id) }
                            .padding(vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(
                                c.name,
                                style = MaterialTheme.typography.bodyLarge,
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            if (index == 0) MetaText("Default")
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                val status = reachability(c)
                                ReachabilityMark(status)
                                MetaText("${status.label} · Updated ${age(c.snapshot?.generatedAt, now)}")
                            }
                        }
                        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, Modifier.size(20.dp), tint = colors.ink)
                    }
                }
            }
        }
        Box(Modifier.fillMaxWidth().background(colors.ground).padding(horizontal = 16.dp, vertical = 8.dp)) {
            PrimaryButton("Pair a client", add)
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
    var deleting by rememberSaveable { mutableStateOf(false) }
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
                if (isDefault) MetaText("Default client", color = colors.ink)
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
        item { SettingsRow("Rename", null, { renaming = true }, chevron = false) }
        if (!isDefault) item { SettingsRow("Set as default", null, { makeDefault(c.id) }, chevron = false) }
        item { SettingsRow("Replace pairing", null, { replace(c.id) }, chevron = false) }
        item { SettingsRow("Remove", null, { deleting = true }, chevron = false) }
    }
    if (deleting)
        MeterkatDialog(
            title = "Remove ${c.name}?",
            onDismiss = { deleting = false },
            confirmLabel = "Remove",
            onConfirm = {
                deleting = false
                remove(c.id)
            },
        ) {
            Text("Its pairing and saved usage will be removed from this phone.")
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
    val colors = MaterialTheme.meterkat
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
                    Row(
                        Modifier.fillMaxWidth()
                            .heightIn(min = 60.dp)
                            .clickable(role = Role.Button) { navigate("alerts:$id") }
                            .padding(vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        ProviderMark(id, 40)
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(
                                providerNames[id] ?: id,
                                style = MaterialTheme.typography.bodyLarge,
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            MetaText(AlertSummary.provider(id, state.preferences, state.providers))
                        }
                        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, Modifier.size(20.dp), tint = colors.ink)
                    }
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
