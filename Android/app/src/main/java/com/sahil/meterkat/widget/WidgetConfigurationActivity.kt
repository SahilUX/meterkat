package com.sahil.meterkat.widget

import android.appwidget.AppWidgetManager
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.lifecycleScope
import com.sahil.meterkat.MeterkatApplication
import com.sahil.meterkat.domain.ProviderList
import com.sahil.meterkat.domain.accountTitle
import com.sahil.meterkat.domain.shortAccount
import com.sahil.meterkat.ui.MeterkatTheme
import com.sahil.meterkat.ui.meterkat
import java.time.Instant
import kotlinx.coroutines.launch

open class WidgetConfigurationActivity : ComponentActivity() {
    protected open val previewOnly: Boolean = false
    internal open val previewKind: WidgetKind? = null
    protected open fun previewState(): com.sahil.meterkat.model.MeterkatState? = null
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setResult(RESULT_CANCELED)
        val widgetId =
            intent.getIntExtra(
                AppWidgetManager.EXTRA_APPWIDGET_ID,
                AppWidgetManager.INVALID_APPWIDGET_ID,
            )
        if (widgetId == AppWidgetManager.INVALID_APPWIDGET_ID && !previewOnly) {
            finish()
            return
        }
        val receiver =
            AppWidgetManager.getInstance(this)
                .getAppWidgetInfo(widgetId)
                ?.provider
                ?.className
                .orEmpty()
        val kind = previewKind ?: when {
                receiver.endsWith("SingleLimitReceiver") -> WidgetKind.SINGLE
                receiver.endsWith("ProviderLimitsReceiver") -> WidgetKind.PROVIDER
                receiver.endsWith("UsageOverviewReceiver") -> WidgetKind.OVERVIEW
                else -> WidgetKind.ALL
            }
        val existing = WidgetSelections.read(this, widgetId)
        val repository = (application as MeterkatApplication).repository
        setContent {
            val liveState by repository.state.collectAsStateWithLifecycle()
            var initialized by remember { mutableStateOf(false) }
            val state = previewState() ?: liveState.takeIf { initialized }
            val providers = state?.let { ProviderList.displayed(it.providers, it.preferences) }.orEmpty()
            var accountId by rememberSaveable { mutableStateOf(existing.account) }
            var windowId by rememberSaveable { mutableStateOf(existing.window) }
            var saving by remember { mutableStateOf(false) }
            var failure by remember { mutableStateOf<String?>(null) }
            LaunchedEffect(Unit) {
                try {
                    repository.initialize()
                    initialized = true
                } catch (cancelled: kotlinx.coroutines.CancellationException) {
                    throw cancelled
                } catch (e: Exception) {
                    failure = "Could not load accounts. Open Meterkat and try again."
                }
            }
            val selected = providers.find { p -> accountId?.let(p::answersTo) == true }
            val requiresAccount = kind == WidgetKind.SINGLE || kind == WidgetKind.PROVIDER
            val windows = if (kind == WidgetKind.SINGLE) selected?.windows.orEmpty() else emptyList()
            val valid = providers.isNotEmpty() && (!requiresAccount || selected != null) && (kind != WidgetKind.SINGLE || windows.any { it.id == windowId })
            MeterkatTheme {
                Surface(Modifier.fillMaxSize()) {
                    Column(
                        Modifier.fillMaxSize()
                            .safeDrawingPadding()
                            .padding(24.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                        Text(
                            "Configure Meterkat widget",
                            style = MaterialTheme.typography.headlineLarge,
                        )
                        if (state?.clients?.isEmpty() != true) {
                            Text(
                                when (kind) {
                                    WidgetKind.SINGLE -> "One limit for a selected account."
                                    WidgetKind.PROVIDER -> "Every limit of a selected account."
                                    WidgetKind.OVERVIEW -> "A compact summary of your visible accounts."
                                    WidgetKind.ALL ->
                                        "Every limit of your visible accounts."
                                }
                            )
                        }
                        if (state == null && failure == null) CircularProgressIndicator()
                        failure?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                        state?.let { data ->
                            if (data.clients.isEmpty()) {
                                Text("Pair a computer in Meterkat first, then add this widget.")
                            } else {
                                if (providers.isEmpty())
                                    Text("No visible accounts. Check your connection and provider settings in Meterkat.")
                                if (requiresAccount) {
                                    Text("Account", style = MaterialTheme.typography.titleMedium)
                                    if (accountId != null && selected == null)
                                        Text(
                                            "The saved account is unavailable. Select an account below."
                                        )
                                    Column(Modifier.selectableGroup()) {
                                        providers.forEach { provider ->
                                            SelectionRow(
                                                "${provider.name} · ${provider.accountTitle ?: provider.account ?: "Unknown account"}",
                                                provider == selected,
                                            ) {
                                                accountId = provider.identityKey
                                                windowId = null
                                            }
                                        }
                                    }
                                }
                                if (kind == WidgetKind.SINGLE) {
                                    Text("Limit", style = MaterialTheme.typography.titleMedium)
                                    Column(Modifier.selectableGroup()) {
                                        windows.forEach { window ->
                                            SelectionRow(window.label, window.id == windowId) { windowId = window.id }
                                        }
                                    }
                                }
                                Text("Preview", style = MaterialTheme.typography.titleMedium)
                                Column(Modifier.fillMaxWidth()) {
                                    val preview =
                                        if (requiresAccount) listOfNotNull(selected) else providers
                                    preview.take(3).forEach { provider ->
                                        val window =
                                            provider.windows.find { it.id == windowId }
                                                ?: if (kind != WidgetKind.SINGLE) widgetHeadline(provider) else null
                                        window?.let {
                                            val used = it.effectivePercent(Instant.now())
                                            Text(listOfNotNull(provider.name, provider.shortAccount(14), it.label).joinToString(" · "))
                                            Text(
                                                "${(if (data.preferences.remaining) 100 - used else used).toInt()}% ${if (data.preferences.remaining) "left" else "used"}",
                                                style = MaterialTheme.typography.headlineSmall,
                                            )
                                            Text(com.sahil.meterkat.ui.resetText(it, Instant.now()),
                                                style = MaterialTheme.typography.bodySmall)
                                            if (kind == WidgetKind.PROVIDER)
                                                (widgetWindows(provider) - it).forEach { other ->
                                                    val otherUsed = other.effectivePercent(Instant.now())
                                                    Row(Modifier.fillMaxWidth()) {
                                                        Text(widgetShortLabel(other), Modifier.weight(1f),
                                                            style = MaterialTheme.typography.bodySmall)
                                                        Text(com.sahil.meterkat.ui.percent(
                                                            if (data.preferences.remaining) 100 - otherUsed else otherUsed),
                                                            style = MaterialTheme.typography.bodySmall)
                                                    }
                                                }
                                        }
                                    }
                                    Text(
                                        "Android updates widgets about every 15 minutes, so a reading can be a little old.",
                                        style = MaterialTheme.typography.bodySmall,
                                    )
                                }

                            }
                        }
                        }
                        if (state?.clients?.isEmpty() == true) {
                            com.sahil.meterkat.ui.PrimaryButton("Open Meterkat", {
                                packageManager.getLaunchIntentForPackage(packageName)?.let { startActivity(it) }
                                finish()
                            })
                        }
                        if (state?.clients?.isNotEmpty() == true) {
                                com.sahil.meterkat.ui.PrimaryButton(
                                    text = if (saving) "Saving…" else "Save widget",
                                    enabled = valid && !saving,
                                    onClick = {
                                        if (previewOnly) return@PrimaryButton
                                        saving = true
                                        lifecycleScope.launch {
                                            try {
                                                WidgetSelections.save(
                                                    this@WidgetConfigurationActivity,
                                                    widgetId,
                                                    WidgetSelection(
                                                        if (requiresAccount) accountId else null,
                                                        if (kind == WidgetKind.SINGLE) windowId
                                                        else null,
                                                        "app",
                                                        windowName = if (kind == WidgetKind.SINGLE) {
                                                            selected?.let { provider ->
                                                                windows.find { it.id == windowId }
                                                                    ?.let { widgetWindowName(it, provider.id) }
                                                            }
                                                        } else null,
                                                    ),
                                                )
                                                updateAllWidgets(this@WidgetConfigurationActivity)
                                                setResult(
                                                    RESULT_OK,
                                                    Intent()
                                                        .putExtra(
                                                            AppWidgetManager.EXTRA_APPWIDGET_ID,
                                                            widgetId,
                                                        ),
                                                )
                                                finish()
                                            } catch (
                                                cancelled: kotlinx.coroutines.CancellationException) {
                                                throw cancelled
                                            } catch (e: Exception) {
                                                saving = false
                                                failure = "Could not save this widget. Try again."
                                            }
                                        }
                                    },
                                    modifier = Modifier.fillMaxWidth(),
                                )
                        }
                        if (state?.clients?.isEmpty() != true)
                            TextButton(onClick = { finish() }) { Text("Cancel") }
                    }
                }
            }
        }
    }
}

@Composable
private fun SelectionRow(label: String, selected: Boolean, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().selectable(selected = selected, role = Role.RadioButton, onClick = onClick)
            .heightIn(min = 48.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, Modifier.weight(1f), color = MaterialTheme.meterkat.ink)
        if (selected) Icon(Icons.Default.Check, contentDescription = null, tint = MaterialTheme.meterkat.ink)
    }
}
