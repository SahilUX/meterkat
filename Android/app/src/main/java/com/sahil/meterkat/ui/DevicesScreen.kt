package com.sahil.meterkat.ui

import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.LinkOff
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.sahil.meterkat.data.DeviceApiException
import com.sahil.meterkat.domain.exactTime
import com.sahil.meterkat.domain.lastActive
import com.sahil.meterkat.domain.relativeTime
import com.sahil.meterkat.model.DeviceEntry
import com.sahil.meterkat.model.DeviceList
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/**
 * An owner-paired client's devices. [confirm] asks for fingerprint, face or screen lock and calls
 * back only when the user passed; nothing is revoked without it.
 */
@Composable
fun DevicesScreen(
    client: String,
    load: suspend () -> DeviceList,
    revoke: suspend (DeviceEntry) -> Unit,
    confirm: (title: String, subtitle: String, (BiometricGate.Outcome) -> Unit) -> Unit,
    onRevokedSelf: () -> Unit,
    now: Instant,
    initialDevice: DeviceEntry? = null,
    /** The open device's id when the caller owns it (so the top bar's back can close it); null otherwise. */
    selectedId: String? = null,
    onSelect: ((String?) -> Unit)? = null,
) {
    val scope = rememberCoroutineScope()
    var list by remember { mutableStateOf<DeviceList?>(null) }
    var loading by remember { mutableStateOf(true) }
    var problem by remember { mutableStateOf<String?>(null) }
    var warning by remember { mutableStateOf(false) }
    var working by remember { mutableStateOf(false) }
    var localSelectedId by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(initialDevice?.id) }
    val currentId = if (onSelect != null) selectedId else localSelectedId
    fun select(id: String?) { if (onSelect != null) onSelect(id) else localSelectedId = id }
    var showExact by remember { mutableStateOf(setOf<String>()) }

    suspend fun reload() {
        loading = true
        try {
            list = load()
            problem = null
            warning = false
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            problem = e.message ?: "Couldn't load the devices."
            warning = true
        } finally {
            loading = false
        }
    }
    LaunchedEffect(Unit) { reload() }

    val view = LocalView.current
    fun doRevoke(device: DeviceEntry) {
        scope.launch {
            working = true
            try {
                revoke(device)
                if (device.current) {
                    onRevokedSelf()
                    return@launch
                }
                reload()
            } catch (e: CancellationException) {
                throw e
            } catch (e: DeviceApiException) {
                problem = e.message
                warning = true
                if (e.kind == DeviceApiException.Kind.Gone) reload() else Haptics.play(view, Haptics.Event.ERROR)
            } catch (e: Exception) {
                problem = e.message ?: "Couldn't revoke the device."
                warning = true
                Haptics.play(view, Haptics.Event.ERROR)
            } finally {
                working = false
            }
        }
    }

    val selected = currentId?.let { id -> list?.devices?.firstOrNull { it.id == id } ?: initialDevice?.takeIf { it.id == id } }
    LaunchedEffect(list, currentId) {
        // Revoked from another device while its page was open.
        if (list != null && currentId != null && selected == null) select(null)
    }
    selected?.let { device ->
        androidx.activity.compose.BackHandler { select(null) }
        Column(Modifier.fillMaxSize().padding(16.dp)) {
            Column(Modifier.weight(1f).verticalScroll(androidx.compose.foundation.rememberScrollState()), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                PlainAction("Back to devices", { select(null) })
                Text(device.name, style = MaterialTheme.typography.displayMedium, color = MaterialTheme.meterkat.ink)
                Field("Role", device.role)
                Field("Authorized", exactTime(device.createdAt))
                Field("Last active", exactTime(device.lastUsedAt))
                problem?.let { Notice(it, warning) }
            }
            DestructiveAction("Revoke", device.name,
                if (device.current) "This phone will stop receiving usage. Pair it again to restore access."
                else "This device will stop receiving usage from $client. Confirm with your fingerprint, face or screen lock.",
                enabled = !working,
                icon = Icons.Default.LinkOff,
            ) {
                confirm("Revoke ${device.name}", client) { outcome ->
                    when (outcome) {
                        BiometricGate.Outcome.Approved -> { select(null); doRevoke(device) }
                        BiometricGate.Outcome.Cancelled -> Unit
                        is BiometricGate.Outcome.Failed -> { problem = outcome.message; warning = true }
                    }
                }
            }
        }
        return
    }

    LazyColumn(
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 32.dp),
        verticalArrangement = Arrangement.spacedBy(24.dp),
    ) {
        item {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(client, style = MaterialTheme.typography.titleLarge, color = MaterialTheme.meterkat.ink)
                    MetaText("Devices that can read this client's usage. Tap a device for details and access controls.")
                }
                PlainAction("Refresh", { scope.launch { reload() } }, enabled = !loading && !working)
            }
        }
        if (loading || working)
            item {
                LinearProgressIndicator(
                    Modifier.fillMaxWidth(),
                    color = MaterialTheme.meterkat.ink,
                    trackColor = MaterialTheme.meterkat.inkFaint,
                )
            }
        problem?.let { item { Notice(it, warning) } }
        list?.let { current ->
            items(current.devices, key = { it.id }) { device ->
                BrandListRow(
                    device.name,
                    "${device.role}${if (device.current) " · This device" else ""} · ${lastActive(device.lastUsedAt, now)}",
                    onClick = { select(device.id) },
                    trailing = {
                        Icon(
                            Icons.AutoMirrored.Filled.KeyboardArrowRight,
                            null,
                            Modifier.size(20.dp),
                            tint = MaterialTheme.meterkat.inkSecondary,
                        )
                    },
                )
            }
            current.sharedToken?.let { shared ->
                item(key = "shared") {
                    val exact = "shared" in showExact
                    Column(
                        Modifier.fillMaxWidth().clickable(role = Role.Button) {
                            showExact = if (exact) showExact - "shared" else showExact + "shared"
                        },
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Text(shared.label, style = MaterialTheme.typography.titleMedium, color = MaterialTheme.meterkat.ink)
                        Field("Role", "shared")
                        Field(
                            "Last active",
                            if (exact) exactTime(shared.lastUsedAt) else lastActive(shared.lastUsedAt, now),
                        )
                        MetaText("Can't be revoked on its own. Run meterkat config rotate-token on the host to retire it.")
                    }
                }
            }
            if (current.devices.isEmpty() && current.sharedToken == null)
                item { Notice("No devices have paired with this client yet.") }
        }
    }

}

@Composable
private fun Field(label: String, value: String) {
    Row(Modifier.semantics(mergeDescendants = true) {}) {
        MetaText(label, Modifier.width(112.dp))
        Text(value, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.meterkat.ink)
    }
}
