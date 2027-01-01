package com.sahil.meterkat.ui

import android.content.Context
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyItemScope
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.background
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.LinkOff
import androidx.compose.material.icons.filled.SwapVert
import androidx.compose.material.icons.filled.WarningAmber
import androidx.compose.material.icons.outlined.Computer
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import com.sahil.meterkat.BuildConfig
import com.sahil.meterkat.domain.About
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import com.sahil.meterkat.background.Alerts
import com.sahil.meterkat.domain.AlertAccess
import com.sahil.meterkat.domain.AccountName
import com.sahil.meterkat.domain.AlertSummary
import com.sahil.meterkat.domain.BackgroundUse
import com.sahil.meterkat.domain.ProviderList
import com.sahil.meterkat.domain.Reachability
import com.sahil.meterkat.domain.UpdateCopy
import com.sahil.meterkat.domain.reachability
import com.sahil.meterkat.domain.roleLabel
import com.sahil.meterkat.domain.systemLabel
import com.sahil.meterkat.model.*
import com.sahil.meterkat.update.UpdateState
import com.sahil.meterkat.widget.hasPlacedWidgets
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
    val backgroundUse = rememberBackgroundUse()
    var hasWidgets by remember { mutableStateOf(hasPlacedWidgets(context)) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { hasWidgets = hasPlacedWidgets(context) }
    LazyColumn(
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 32.dp),
        verticalArrangement = Arrangement.spacedBy(0.dp),
    ) {
        val added = ProviderList.added(state.preferences, state.providers)
            .map { AlertSummary.preferences(state.preferences, it) }
        if (!demo && backgroundUse.warning != null && BackgroundUse.matters(added, hasWidgets))
            item { BackgroundUseWarning(backgroundUse, Modifier.padding(bottom = 16.dp)) }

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
        item { NavRow("Providers", AlertSummary.providers(state.preferences, state.providers)) { navigate("providers") } }
        item { NavRow("Alerts", AlertSummary.alerts(state.preferences, state.providers)) { navigate("alerts") } }

        // Appearance
        item { Section("Appearance") }
        item { NavRow("Appearance", if (state.preferences.remaining) "Remaining · System theme" else "Used · System theme") { navigate("display") } }

        // Platform
        item { Section("Platform") }
        item { SettingsRow("Background use", backgroundUse.status, { openBackgroundUse(context, backgroundUse) }, chevron = false) }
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
            item { TextRow("On your computer", it) }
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

/** A provider with its status line, opening its page. */
@Composable
private fun ProviderRow(id: String, state: MeterkatState, modifier: Modifier = Modifier, open: () -> Unit) {
    val prefs = state.preferences.providers[id] ?: ProviderPreferences()
    val provider = state.providers.firstOrNull { it.id == id }
    val status =
        when {
            provider == null -> "Not reported by your computer"
            provider.status != "ok" -> AlertSummary.status(provider)
            else -> listOfNotNull(AlertSummary.status(provider).takeIf { provider.planLabel != null || !prefs.limitAlerts },
                if (prefs.limitAlerts) "alert at ${prefs.limitThreshold.toInt()}%" else null).joinToString(" · ")
        }.let { AlertSummary.accounts(id, state.preferences, state.providers) ?: it }
    BrandListRow(
        providerNames[id] ?: id,
        status,
        modifier = modifier,
        onClick = open,
        leading = { ProviderMark(id, 40) },
        trailing = {
            Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, Modifier.size(20.dp), tint = MaterialTheme.meterkat.inkSecondary)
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
                "Pair a computer running Meterkat to see its usage here.",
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
            (c.companionVersion ?: c.snapshot?.companionVersion)?.let { "Meterkat $it" },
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


/**
 * Providers: the added ones, one row each, like Clients. The top bar has the plus and the sort.
 * Long-press a row and drag it to reorder.
 */
@Composable
fun ProvidersScreen(state: MeterkatState, navigate: (String) -> Unit, update: (UsagePreferences) -> Unit) {
    val saved = ProviderList.added(state.preferences, state.providers)
    if (saved.isEmpty()) {
        Column(Modifier.padding(horizontal = 20.dp, vertical = 16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text("No providers yet", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.meterkat.ink)
            MetaText("Add one with the plus at the top.")
        }
        return
    }
    val reorder = rememberReorder(saved) { update(ProviderList.reorder(it, state.preferences)) }
    LazyColumn(
        Modifier.fillMaxSize().reorderable(reorder),
        reorder.list,
        contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = 8.dp, bottom = 32.dp),
        // The list's own scrolling would take the finger and cancel the drag.
        userScrollEnabled = reorder.dragged == null,
    ) {
        items(reorder.keys, key = { it }) { id ->
            ReorderableRow(reorder, id) { actions -> ProviderRow(id, state, actions) { navigate("provider:$id") } }
        }
    }
}

/** Rows of a list that are held and dragged into another order. Other rows may stand around them. */
private class Reorder(val list: LazyListState, saved: List<String>, val save: (List<String>) -> Unit) {
    var saved by mutableStateOf(saved)
    var keys by mutableStateOf(saved)
    var dragged by mutableStateOf<String?>(null)
    var offset by mutableFloatStateOf(0f)

    fun move(from: Int, to: Int) = commit(ProviderList.moved(keys, from, to))

    fun commit(order: List<String>) {
        if (order != saved) save(order)
    }
}

@Composable
private fun rememberReorder(saved: List<String>, save: (List<String>) -> Unit): Reorder {
    val list = rememberLazyListState()
    val latest by rememberUpdatedState(save)
    val reorder = remember { Reorder(list, saved) { latest(it) } }
    LaunchedEffect(saved) {
        reorder.saved = saved
        if (reorder.dragged == null) reorder.keys = saved
    }
    return reorder
}

@Composable
private fun Modifier.reorderable(reorder: Reorder): Modifier {
    val view = LocalView.current
    return pointerInput(reorder) {
        fun rows() = reorder.list.layoutInfo.visibleItemsInfo.filter { it.key in reorder.keys }
        detectDragGesturesAfterLongPress(
            onDragStart = { start ->
                reorder.dragged = rows()
                    .firstOrNull { start.y.toInt() - reorder.list.layoutInfo.beforeContentPadding in it.offset..(it.offset + it.size) }?.key as? String
                reorder.offset = 0f
                if (reorder.dragged != null) Haptics.play(view, Haptics.Event.COMMIT)
            },
            onDrag = { change, amount ->
                val rows = rows()
                val row = rows.firstOrNull { it.key == reorder.dragged } ?: return@detectDragGesturesAfterLongPress
                change.consume()
                reorder.offset += amount.y
                val middle = row.offset + reorder.offset + row.size / 2f
                val over = rows.firstOrNull { it.key != row.key && middle.toInt() in it.offset..(it.offset + it.size) }
                if (over != null) {
                    reorder.keys = ProviderList.moved(reorder.keys, reorder.keys.indexOf(row.key), reorder.keys.indexOf(over.key))
                    reorder.offset += row.offset - over.offset
                    Haptics.play(view, Haptics.Event.SELECTION)
                }
            },
            onDragEnd = {
                // A refresh during the drag may have added or removed a row.
                reorder.keys = reorder.keys.filter { it in reorder.saved } + (reorder.saved - reorder.keys.toSet())
                if (reorder.dragged != null) {
                    reorder.commit(reorder.keys)
                    Haptics.play(view, Haptics.Event.COMMIT)
                }
                reorder.dragged = null
                reorder.offset = 0f
            },
            onDragCancel = { reorder.keys = reorder.saved; reorder.dragged = null; reorder.offset = 0f },
        )
    }
}

/** One row of a [Reorder]. [content] gets the modifier with "Move up" and "Move down" for TalkBack. */
@Composable
private fun LazyItemScope.ReorderableRow(reorder: Reorder, key: String, content: @Composable (Modifier) -> Unit) {
    val index = reorder.keys.indexOf(key)
    val lifted = reorder.dragged == key
    Box(
        (if (lifted) Modifier.zIndex(1f).graphicsLayer { translationY = reorder.offset } else Modifier.animateItem())
            .background(if (lifted) MaterialTheme.meterkat.raised else MaterialTheme.meterkat.ground)
    ) {
        content(
            Modifier.semantics {
                customActions = listOfNotNull(
                    if (index > 0) CustomAccessibilityAction("Move up") { reorder.move(index, index - 1); true } else null,
                    if (index < reorder.keys.lastIndex) CustomAccessibilityAction("Move down") { reorder.move(index, index + 1); true } else null,
                )
            }
        )
    }
}

/** The top bar's sort for Providers. "My order" is the one dragged in the list. */
@Composable
fun ProviderSortMenu(prefs: UsagePreferences, update: (UsagePreferences) -> Unit) {
    var open by remember { mutableStateOf(false) }
    val sort = prefs.providerSort
    val keys = listOf(
        ProviderSort.MANUAL to "My order",
        ProviderSort.NAME to "Name",
        ProviderSort.USAGE_LEFT to "Usage left",
        ProviderSort.NEXT_RESET to "Next reset",
    )
    val directions = when (sort.key) {
        ProviderSort.NAME -> listOf("A to Z", "Z to A")
        ProviderSort.USAGE_LEFT -> listOf("Least left first", "Most left first")
        ProviderSort.NEXT_RESET -> listOf("Soonest first", "Latest first")
        else -> emptyList()
    }
    fun choose(new: ProviderSort) {
        open = false
        update(prefs.copy(providerSort = new))
    }
    Box {
        IconButton(onClick = { open = true }) { Icon(Icons.Default.SwapVert, "Sort providers") }
        DropdownMenu(open, { open = false }, containerColor = MaterialTheme.meterkat.raised) {
            keys.forEach { (key, label) -> Choice(label, key == sort.key || (key == ProviderSort.MANUAL && directions.isEmpty())) { choose(sort.copy(key = key)) } }
            if (directions.isNotEmpty()) HorizontalDivider()
            directions.forEachIndexed { index, label ->
                Choice(label, sort.descending == (index == 1)) { choose(sort.copy(descending = index == 1)) }
            }
        }
    }
}

@Composable
private fun Choice(label: String, chosen: Boolean, choose: () -> Unit) {
    DropdownMenuItem(
        text = { Text(label, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.meterkat.ink) },
        onClick = choose,
        modifier = Modifier.semantics { selected = chosen },
        trailingIcon = { if (chosen) Icon(Icons.Default.Check, null, tint = MaterialTheme.meterkat.ink) },
    )
}

/** The providers not added yet. One tap adds one and closes the sheet. */
@Composable
fun ColumnScope.AddProviderSheet(state: MeterkatState, close: () -> Unit, add: (String) -> Unit) {
    val rest = ProviderList.toAdd(state.preferences, state.providers)
    Text(
        "Add a provider",
        Modifier.padding(horizontal = 20.dp, vertical = 12.dp).semantics { heading() },
        style = MaterialTheme.typography.headlineLarge,
        color = MaterialTheme.meterkat.ink,
    )
    LazyColumn(contentPadding = PaddingValues(start = 20.dp, end = 20.dp, bottom = 32.dp)) {
        if (rest.isEmpty()) item { MetaText("Every provider Meterkat supports is already added.") }
        items(rest, key = { it }) { id ->
            BrandListRow(
                providerNames[id] ?: id,
                ProviderList.hint(id, state.providers),
                onClick = { add(id); close() },
                leading = { ProviderMark(id, 40) },
            )
        }
    }
}

/** The provider's mark and name, then its account and any problem, at the top of its pages. */
@Composable
private fun ProviderHeader(id: String, state: MeterkatState) {
    val colors = MaterialTheme.meterkat
    AlertSummary.accounts(id, state.preferences, state.providers)?.let {
        return AccountsHeader(id, providerNames[id] ?: id, it)
    }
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

@Composable
private fun AccountsHeader(id: String, title: String, detail: String) {
    Row(
        Modifier.semantics(mergeDescendants = true) {},
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        ProviderGlyph(id, 32)
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                AccountName.wrapping(title),
                Modifier.semantics { contentDescription = title },
                style = MaterialTheme.typography.titleLarge,
                color = MaterialTheme.meterkat.ink,
            )
            MetaText(detail)
        }
    }
}

/** One provider: its accounts, the way to its alerts, and turning it off. */
@Composable
fun ProviderSettingsScreen(
    id: String,
    state: MeterkatState,
    navigate: (String) -> Unit,
    update: (UsagePreferences) -> Unit,
) {
    val name = providerNames[id] ?: id
    val added = ProviderList.isAdded(id, state.preferences, state.providers)
    val accounts = ProviderList.accounts(id, state.providers, state.preferences).takeIf { added && it.size > 1 }.orEmpty()
    val reorder = rememberReorder(accounts.map { it.identityKey }) { update(ProviderList.reorderAccounts(it, state.preferences)) }
    LazyColumn(
        Modifier.reorderable(reorder),
        reorder.list,
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 32.dp),
        verticalArrangement = Arrangement.spacedBy(if (accounts.isEmpty()) 8.dp else 0.dp),
        userScrollEnabled = reorder.dragged == null,
    ) {
        item { ProviderHeader(id, state) }
        if (accounts.isNotEmpty()) {
            item { Section("Accounts") }
            items(reorder.keys.filter { key -> accounts.any { it.identityKey == key } }, key = { it }) { key ->
                ReorderableRow(reorder, key) { actions -> AccountRow(key, accounts, state.preferences, actions) { navigate("account:$key") } }
            }
            item {
                MetaText(
                    "Hold and drag to change the order. The app, widgets and watch use it too.",
                    Modifier.padding(top = 4.dp, bottom = 24.dp),
                )
            }
        }
        if (added) {
            item {
                NavRow("Alerts", AlertSummary.provider(id, state.preferences, state.providers)) { navigate("provider-alerts:$id") }
            }
            if (accounts.isNotEmpty())
                item { MetaText("For every account that doesn't have its own.", Modifier.padding(bottom = 24.dp)) }
            item {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    PlainAction("Turn off $name", {
                        update(ProviderList.set(id, false, state.preferences))
                        navigate("providers")
                    }, modifier = Modifier.offset(x = (-12).dp))
                    MetaText("Takes $name out of the app, widgets and alerts. Nothing is deleted, and you can add it again with the plus.")
                }
            }
        } else item { PlainAction("Add $name", { update(ProviderList.set(id, true, state.preferences)) }, modifier = Modifier.offset(x = (-12).dp)) }
    }
}

/** An account in its provider's list: its number in the app, its name and its plan. */
@Composable
private fun AccountRow(key: String, accounts: List<ProviderUsage>, prefs: UsagePreferences, modifier: Modifier, open: () -> Unit) {
    val index = accounts.indexOfFirst { it.identityKey == key }
    val account = accounts.getOrNull(index) ?: return
    val names = accounts.map { it.account }
    val full = AccountName.full(names, index)
    val number = accounts.filter { ProviderList.isShown(it, prefs) }.indexOf(account).takeIf { it >= 0 }?.plus(1)
    val detail = AlertSummary.account(account, prefs)
    val fontScale = LocalDensity.current.fontScale
    val badge = (24 * fontScale).coerceIn(24f, 36f).dp
    val colors = MaterialTheme.meterkat
    BrandListRow(
        AccountName.wrapping(if (fontScale >= 1.6f) AccountName.short(names, index, 20) else full),
        detail,
        modifier = modifier.semantics {
            contentDescription = listOfNotNull(number?.let { "Account $it" }, full, detail).joinToString()
        },
        onClick = open,
        leading = {
            if (number == null) Icon(Icons.Outlined.VisibilityOff, null, Modifier.size(badge), tint = colors.inkSecondary)
            else Box(Modifier.size(badge).background(colors.ink, CircleShape), contentAlignment = Alignment.Center) {
                Text(
                    "$number",
                    style = MaterialTheme.typography.labelLarge.copy(
                        fontSize = with(LocalDensity.current) { (badge * 0.55f).toSp() },
                        lineHeight = with(LocalDensity.current) { (badge * 0.7f).toSp() },
                        fontWeight = FontWeight.Bold,
                    ),
                    color = colors.ground,
                )
            }
        },
        trailing = { Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, Modifier.size(20.dp), tint = colors.inkSecondary) },
    )
}

/** One account of a provider that has several: whether it is shown, and its alerts. [key] is its `identityKey`. */
@Composable
fun AccountSettingsScreen(key: String, state: MeterkatState, update: (UsagePreferences) -> Unit) {
    val prefs = state.preferences
    val id = key.substringBefore('|')
    val name = providerNames[id] ?: id
    val accounts = ProviderList.accounts(id, state.providers, prefs)
    val index = accounts.indexOfFirst { it.identityKey == key }
    val account = accounts.getOrNull(index)
    if (account == null) {
        MetaText("This account is no longer on your computer.", Modifier.padding(16.dp))
        return
    }
    val shown = ProviderList.isShown(account, prefs)
    val onlyOne = shown && accounts.count { ProviderList.isShown(it, prefs) } == 1
    val own = ProviderList.hasOwnAlerts(account, prefs)
    val alerts = ProviderList.alerts(account, prefs)
    val controls = rememberAlertControls(id, listOf(account), alerts, state) { update(ProviderList.setAlerts(it, account, prefs)) }
    LazyColumn(
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 32.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        item {
            AccountsHeader(
                id,
                AccountName.full(accounts.map { it.account }, index),
                "$name · ${if (shown) AlertSummary.status(account) else "Hidden"}",
            )
        }
        item {
            Column(Modifier.padding(top = 16.dp, bottom = 16.dp)) {
                BrandSwitchRow(
                    "Show this account",
                    null,
                    shown,
                    { update(ProviderList.setShown(it, account, prefs)) },
                    enabled = !onlyOne,
                )
                MetaText(
                    if (onlyOne) "This is the only account shown. To hide it, turn off $name."
                    else "When off, it's hidden from the app, widgets, watch and alerts. Nothing is deleted."
                )
            }
        }
        if (shown) {
            item {
                SwitchRow("Same alerts as $name", if (own) null else AlertSummary.provider(id, prefs, state.providers), !own) { same ->
                    update(ProviderList.setAlerts(if (same) null else AlertSummary.preferences(prefs, id), account, prefs))
                }
            }
            if (own) alertControls(controls)
        }
    }
}

private fun alertsAccess(context: Context): AlertAccess =
    listOf(Alerts.CHANNEL_LIMITS, Alerts.CHANNEL_RESETS)
        .map { Alerts.access(context, it) }
        .firstOrNull { it != AlertAccess.Allowed } ?: AlertAccess.Allowed

/** Alerts: Android's notification permission, then the alerts of every provider that is on. */
@Composable
fun AlertsScreen(state: MeterkatState, navigate: (String) -> Unit, onAllowed: () -> Unit) {
    val context = LocalContext.current
    val backgroundUse = rememberBackgroundUse()
    var access by remember { mutableStateOf(alertsAccess(context)) }
    val allow = rememberAlertSwitch(state.loaded) {
        access = alertsAccess(context)
        onAllowed()
    }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { access = alertsAccess(context) }
    val on = ProviderList.added(state.preferences, state.providers)
    LazyColumn(contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 32.dp)) {
        item {
            SettingsRow(
                "Notifications",
                when (access) {
                    AlertAccess.Allowed -> "Allowed in Android"
                    AlertAccess.AppOff -> "Off in Android. Tap to allow them"
                    AlertAccess.ChannelOff -> "Partly off in Android. Tap to change"
                },
                {
                    if (access == AlertAccess.AppOff) allow(Alerts.CHANNEL_LIMITS, "")
                    else context.startActivity(notificationSettings(context))
                },
                chevron = false,
            )
        }
        if (backgroundUse.warning != null)
            item { BackgroundUseWarning(backgroundUse, Modifier.padding(vertical = 8.dp)) }
        if (on.isEmpty())
            item { MetaText("No providers are added, so none send alerts. Add them under Providers.", Modifier.padding(top = 8.dp)) }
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
        }
    }
}

/** One provider's alerts: limit warnings with their threshold, and reset reminders per limit. */
@Composable
fun ProviderAlertsScreen(
    id: String,
    state: MeterkatState,
    update: (UsagePreferences) -> Unit,
) {
    val prefs = AlertSummary.preferences(state.preferences, id)
    val backgroundUse = rememberBackgroundUse()
    val controls = rememberAlertControls(id, state.providers, prefs, state) {
        update(state.preferences.copy(providers = state.preferences.providers + (id to it)))
    }
    LazyColumn(
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 32.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        item { ProviderHeader(id, state) }
        if (!prefs.enabled)
            item { MetaText("Alerts are off because ${providerNames[id] ?: id} isn't added. Add it under Providers.") }
        else {
            alertControls(controls)
            item {
                Box(Modifier.padding(top = 16.dp)) {
                    if (backgroundUse.warning != null) BackgroundUseWarning(backgroundUse)
                    else Notice("Warnings use fresh usage only, checked about every 15 minutes in the background.")
                }
            }
        }
    }
}

/** What the alert controls of a provider, or of an account with its own, show and change. */
private class AlertControls(
    val alerts: ProviderPreferences,
    /** The limits it can remind about, and their names. */
    val windows: List<Pair<String, String>>,
    val remaining: Boolean,
    val save: (ProviderPreferences) -> Unit,
    /** Turns an alert on once Android lets it through. The key is the limit's id, or empty for limit warnings. */
    val turnOn: (channel: String, key: String) -> Unit,
)

@Composable
private fun rememberAlertControls(
    id: String,
    reported: List<ProviderUsage>,
    alerts: ProviderPreferences,
    state: MeterkatState,
    save: (ProviderPreferences) -> Unit,
): AlertControls {
    val turnOn =
        rememberAlertSwitch(state.loaded) { window ->
            save(
                if (window.isEmpty()) alerts.copy(limitAlerts = true)
                else alerts.copy(resetWindows = alerts.resetWindows + window)
            )
        }
    val labels = reported.filter { it.id == id }.flatMap { it.windows }
    val windows = AlertSummary.windows(id, reported).map { window ->
        window to (labels.firstOrNull { it.id == window }?.label ?: window.replace('_', ' ').replaceFirstChar(Char::uppercase))
    }
    return AlertControls(alerts, windows, state.preferences.remaining, save, turnOn)
}

private fun LazyListScope.alertControls(controls: AlertControls) {
    val alerts = controls.alerts
    item {
        SwitchRow(
            "Limit warnings",
            "Once per limit cycle when usage crosses your threshold.",
            alerts.limitAlerts,
        ) {
            if (it) controls.turnOn(Alerts.CHANNEL_LIMITS, "") else controls.save(alerts.copy(limitAlerts = false))
        }
    }
    item {
        val colors = MaterialTheme.meterkat
        val remaining = controls.remaining
        var threshold by remember(alerts.limitThreshold) { mutableFloatStateOf(alerts.limitThreshold.toFloat()) }
        Column {
            Text(
                "Warn at ${percent(if (remaining) 100 - threshold.toDouble() else threshold.toDouble())} ${if (remaining) "left" else "used"}",
                style = MaterialTheme.typography.bodyLarge,
                color = if (alerts.limitAlerts) colors.ink else colors.inkSecondary,
            )
            val view = LocalView.current
            Slider(
                threshold,
                {
                    if (it != threshold) Haptics.play(view, Haptics.Event.SELECTION)
                    threshold = it
                },
                valueRange = 50f..100f,
                steps = 9,
                onValueChangeFinished = { controls.save(alerts.copy(limitThreshold = threshold.toDouble())) },
                enabled = alerts.limitAlerts,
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
    controls.windows.forEach { (window, label) ->
        item {
            SwitchRow(
                label,
                "Notify when a used limit resets.",
                window in alerts.resetWindows,
            ) { enabled ->
                if (enabled) controls.turnOn(Alerts.CHANNEL_RESETS, window)
                else controls.save(alerts.copy(resetWindows = alerts.resetWindows - window))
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
