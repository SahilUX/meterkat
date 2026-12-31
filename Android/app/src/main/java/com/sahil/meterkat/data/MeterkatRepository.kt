package com.sahil.meterkat.data

import android.content.Context
import com.sahil.meterkat.domain.DesignMigration
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import androidx.room.Room
import com.sahil.meterkat.domain.ClientMerge
import com.sahil.meterkat.domain.PairingPlan
import com.sahil.meterkat.domain.UNREACHABLE_ERROR
import com.sahil.meterkat.domain.isSameComputer
import com.sahil.meterkat.domain.planPairing
import com.sahil.meterkat.domain.removalHint
import com.sahil.meterkat.model.*
import java.util.UUID
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

private val Context.preferences by preferencesDataStore("meterkat_preferences")

class MeterkatRepository(private val context: Context) {
    private val db =
        Room.databaseBuilder(context, MeterkatDatabase::class.java, "meterkat.db").build()
    private val dao = db.clients()
    private val vault = TokenVault()
    private val transport = CompanionTransport()
    private val mutex = Mutex()
    private val preferencesKey = stringPreferencesKey("display")
    private val accountNamesKey = stringPreferencesKey("account_names")
    private val onboardingKey = booleanPreferencesKey("onboarding_done")
    /** Set the moment onboarding is completed, so a publish that races the disk write agrees. */
    @Volatile private var onboardingMarked = false
    private val mutable = MutableStateFlow(MeterkatState(loaded = false))
    val state = mutable.asStateFlow()
    private var ready = false

    private suspend fun readPreferences(): UsagePreferences {
        val raw = context.preferences.data.first()[preferencesKey]
        val stored = raw?.let { usageJson.decodeFromString<UsagePreferences>(it) } ?: UsagePreferences()
        // The 2026 design drops the bars/graphs choice: move to graphs once and remember that.
        val migrated = DesignMigration.apply(stored)
        // Settings this build no longer has (such as "Use system colours", gone in 2.8.2) are
        // dropped from storage once, by writing the preferences back without them.
        if (migrated !== stored || (raw != null && DesignMigration.hasRetiredKeys(raw)))
            context.preferences.edit { it[preferencesKey] = usageJson.encodeToString(migrated) }
        return migrated
    }

    /**
     * Whether onboarding is over. A phone that already has a client was paired before this flag
     * existed (or by a pairing link), so it counts as done and is remembered as such.
     */
    private suspend fun onboardingDone(hasClients: Boolean): Boolean {
        val stored = onboardingMarked || context.preferences.data.first()[onboardingKey] == true
        if (!stored && hasClients) {
            onboardingMarked = true
            context.preferences.edit { it[onboardingKey] = true }
        }
        return stored || hasClients
    }

    /** Records that onboarding is over: for good, and in the state right away. */
    suspend fun completeOnboarding() {
        onboardingMarked = true
        mutable.update { it.copy(onboardingDone = true) }
        context.preferences.edit { it[onboardingKey] = true }
    }

    private suspend fun publish(loading: Boolean = false) =
        withContext(Dispatchers.IO) {
            val clients = dao.all().map { usageJson.decodeFromString<ClientRecord>(it.payload) }
            val names = context.preferences.data.first()[accountNamesKey]
                ?.let { runCatching { usageJson.decodeFromString<AccountNames>(it) }.getOrNull() } ?: AccountNames()
            val merged =
                ClientMerge.merge(
                    clients,
                    readPreferences(),
                    loading,
                    onboardingDone(clients.isNotEmpty()),
                    names,
                )
            if (merged.accountNames != names)
                context.preferences.edit { it[accountNamesKey] = usageJson.encodeToString(merged.accountNames) }
            mutable.value = merged
            ready = true
            WearUsagePublisher.publish(context, mutable.value)
        }

    suspend fun initialize() = mutex.withLock { if (!ready) publish() }

    suspend fun widgetState(): MeterkatState {
        initialize()
        return state.value
    }

    suspend fun refresh() {
        try {
            mutex.withLock {
                publish(loading = true)
                try {
                    coroutineScope {
                        val semaphore = kotlinx.coroutines.sync.Semaphore(4)
                        dao.all()
                            .map { row ->
                                async(Dispatchers.IO) {
                                    semaphore.acquire()
                                    try {
                                        val client =
                                            usageJson.decodeFromString<ClientRecord>(row.payload)
                                        val token = vault.decrypt(row.encryptedToken)
                                        val updated =
                                            try {
                                                withMachineInfo(
                                                    transport.fetch(client, token),
                                                    token,
                                                )
                                            } catch (e: CancellationException) {
                                                throw e
                                            } catch (e: CompanionHttpError) {
                                                client.copy(
                                                    error = e.message,
                                                    authRejected = e.code == 401 || e.code == 403,
                                                )
                                            } catch (_: Exception) {
                                                client.copy(error = UNREACHABLE_ERROR)
                                            }
                                        dao.save(
                                            row.copy(payload = usageJson.encodeToString(updated))
                                        )
                                    } finally {
                                        semaphore.release()
                                    }
                                }
                            }
                            .awaitAll()
                    }
                } finally {
                    withContext(NonCancellable) { publish() }
                }
            }
        } finally {
            withContext(NonCancellable) { afterChange() }
        }
    }

    /**
     * Pairs from a link, which gives this phone its own token on that computer. A computer already
     * listed gets the new token instead of a second entry; [ownerFor] names it when the user asked
     * for owner access on it. Saves the pairing and refreshes. False when it was saved but the
     * computer didn't give usage.
     */
    suspend fun pair(raw: String, replaceId: String? = null, ownerFor: String? = null): Boolean {
        val candidate = PairingLinks.parse(raw)
        if (ownerFor != null) {
            val existing = mutex.withLock { clientRows().firstOrNull { it.first.id == ownerFor }?.first }
            require(existing != null && isSameComputer(existing, candidate)) {
                "That link is for a different client."
            }
        }
        val redeemed = candidate.pairingCode?.let { transport.redeemPairingCode(candidate, deviceName()) }
        val token = redeemed?.token ?: candidate.token
        val role = redeemed?.takeIf { it.deviceId != null }?.role
        val companionId = if (role == null) null else transport.companionId(candidate.routes, token)
        var refused: PairingPlan.Refuse? = null
        var replaced: ClientRecord? = null
        var saved: String? = null
        mutex.withLock {
            val rows = dao.all()
            val plan =
                planPairing(clientRows().map { it.first }, candidate.routes, companionId, role, replaceId, ownerFor)
            if (plan is PairingPlan.Refuse) {
                refused = plan
                return@withLock
            }
            val update = plan as? PairingPlan.Update
            require(
                rows.none { row ->
                    row.id != update?.id &&
                        runCatching {
                                vault.decrypt(row.encryptedToken) == token &&
                                    usageJson.decodeFromString<ClientRecord>(row.payload).routes ==
                                        candidate.routes
                            }
                            .getOrDefault(false)
                }
            ) {
                "This client is already paired."
            }
            val id = update?.id ?: UUID.randomUUID().toString()
            saved = id
            val old = rows.firstOrNull { it.id == id }
            replaced = update?.previous
            val client =
                update?.previous?.takeIf { replaceId == null }?.let { previous ->
                    // An address the link leaves out may be another computer's, left by an earlier
                    // link, and mustn't get the new token.
                    previous.copy(
                        routes = candidate.routes,
                        lastRoute = previous.lastRoute?.takeIf { it in candidate.routes },
                        error = null,
                        authRejected = false,
                        role = role,
                        deviceId = redeemed?.deviceId,
                    )
                }
                    ?: ClientRecord(
                        id,
                        candidate.name?.takeIf { it.isNotBlank() } ?: "Client ${rows.size+1}",
                        candidate.routes,
                        role = role,
                        deviceId = redeemed?.deviceId,
                    )
            dao.save(
                ClientEntity(
                    id,
                    old?.position ?: rows.size,
                    usageJson.encodeToString(client),
                    vault.encrypt(token),
                )
            )
            publish()
        }
        val link = ClientRecord("", "", candidate.routes)
        refused?.let { plan ->
            val spare = redeemed?.deviceId ?: throw IllegalArgumentException(plan.message)
            // The new device can only remove itself, with its own token: its id comes from the link's
            // server, so it never goes into a revoke made with a saved owner token.
            if (role == "owner" && revokeQuietly(link, token, spare)) throw IllegalArgumentException(plan.message)
            throw IllegalArgumentException(
                "${plan.message} That computer now lists this phone as ${if (role == "owner") "an owner" else "a viewer"}. " +
                    "To remove it, ${removalHint(spare)}."
            )
        }
        // This phone's earlier device on the same computer has no use any more. Only an owner can
        // revoke, and an id saved under an address the link doesn't have may be another computer's.
        replaced?.takeIf { role == "owner" && candidate.routes.containsAll(it.routes) }
            ?.deviceId?.takeIf { it != redeemed?.deviceId }?.let { revokeQuietly(link, token, it) }
        com.sahil.meterkat.background.RefreshWorker.schedule(context)
        refresh()
        return state.value.clients.firstOrNull { it.id == saved }?.error == null
    }

    /** When this fails, the device stays in the computer's list, where an owner can revoke it. */
    private suspend fun revokeQuietly(client: ClientRecord, token: String, deviceId: String): Boolean =
        try {
            transport.revoke(client, token, deviceId)
            true
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            false
        }

    private suspend fun clientRows(): List<Pair<ClientRecord, ClientEntity>> =
        withContext(Dispatchers.IO) {
            dao.all().map { usageJson.decodeFromString<ClientRecord>(it.payload) to it }
        }

    /** What this phone is called in a computer's device list. */
    private fun deviceName(): String =
        runCatching {
                android.provider.Settings.Global.getString(context.contentResolver, "device_name")
            }
            .getOrNull()
            ?.trim()
            ?.takeIf { it.isNotEmpty() } ?: android.os.Build.MODEL.orEmpty()

    /** Role, OS and version from GET /v1/me. A failure keeps what was known before. */
    private suspend fun withMachineInfo(client: ClientRecord, token: String): ClientRecord =
        try {
            val me = transport.me(client, token)
            if (me == null) // companion older than 2.5.0
                client.copy(
                    role = null,
                    deviceId = null,
                    platform = null,
                    headless = null,
                    companionVersion = client.snapshot?.companionVersion,
                )
            else
                client.copy(
                    role = me.role,
                    deviceId = me.deviceId,
                    platform = me.platform,
                    headless = me.headless,
                    companionVersion = me.companionVersion ?: client.snapshot?.companionVersion,
                )
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            client.copy(companionVersion = client.companionVersion ?: client.snapshot?.companionVersion)
        }

    /** The computer's devices. Owner-paired computers only. */
    suspend fun devices(id: String): DeviceList {
        val (client, token) = ownerClient(id)
        return rejectionMarked(id) { transport.devices(client, token) }
    }

    /** Revokes one device. Revoking this phone's own device marks the computer as rejected. */
    suspend fun revokeDevice(id: String, device: DeviceEntry) {
        val (client, token) = ownerClient(id)
        rejectionMarked(id) { transport.revoke(client, token, device.id) }
        if (device.current) markRejected(id)
    }

    private suspend fun ownerClient(id: String): Pair<ClientRecord, String> =
        withContext(Dispatchers.IO) {
            val row = dao.all().firstOrNull { it.id == id } ?: error("That client is gone.")
            val client = usageJson.decodeFromString<ClientRecord>(row.payload)
            require(client.isOwner) { "This client is paired as a viewer. Get owner access first." }
            client to vault.decrypt(row.encryptedToken)
        }

    private suspend fun <T> rejectionMarked(id: String, block: suspend () -> T): T =
        try {
            block()
        } catch (e: DeviceApiException) {
            if (e.kind == DeviceApiException.Kind.Rejected) markRejected(id)
            throw e
        }

    private suspend fun markRejected(id: String) = mutate {
        val row = dao.all().firstOrNull { it.id == id } ?: return@mutate
        val client = usageJson.decodeFromString<ClientRecord>(row.payload)
        dao.save(
            row.copy(
                payload =
                    usageJson.encodeToString(
                        client.copy(
                            error = "Pairing token rejected. Generate a new pairing link.",
                            authRejected = true,
                            role = null,
                            deviceId = null,
                        )
                    )
            )
        )
    }

    suspend fun rename(id: String, name: String) = mutate {
        require(name.isNotBlank()) { "Enter a client name." }
        val row = dao.all().first { it.id == id }
        val client = usageJson.decodeFromString<ClientRecord>(row.payload)
        dao.save(row.copy(payload = usageJson.encodeToString(client.copy(name = name.trim()))))
    }

    suspend fun remove(id: String) = mutate {
        dao.delete(id)
        if (dao.all().isEmpty())
            androidx.work.WorkManager.getInstance(context).cancelUniqueWork("meterkat-refresh")
    }

    suspend fun makeDefault(id: String) = mutate {
        val ids = dao.all().map { it.id }
        require(id in ids)
        dao.reorder(listOf(id) + ids.filter { it != id })
    }

    suspend fun updatePreferences(preferences: UsagePreferences) = mutate {
        context.preferences.edit { it[preferencesKey] = usageJson.encodeToString(preferences) }
    }

    suspend fun probe(id: String, route: CompanionRoute): String =
        withContext(Dispatchers.IO) {
            val row = dao.all().first { it.id == id }
            // Pairing may have replaced the addresses and the token since the screen listed this route.
            require(route in usageJson.decodeFromString<ClientRecord>(row.payload).routes) { "This address was replaced." }
            transport.probe(route, vault.decrypt(row.encryptedToken))
            "Connected"
        }

    private suspend fun mutate(action: suspend () -> Unit) {
        mutex.withLock {
            action()
            publish()
        }
        afterChange()
    }

    private suspend fun afterChange() =
        withContext(Dispatchers.IO) {
            com.sahil.meterkat.background.Alerts.process(context, state.value)
            com.sahil.meterkat.widget.updateAllWidgets(context)
        }
}
