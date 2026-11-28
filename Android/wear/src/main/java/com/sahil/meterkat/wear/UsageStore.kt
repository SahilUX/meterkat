package com.sahil.meterkat.wear

import android.content.Context
import com.google.android.gms.wearable.DataMapItem
import com.google.android.gms.wearable.Wearable
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withTimeoutOrNull

/**
 * The last usage the phone sent, kept on the watch so complications and the tile work without the
 * app open. The Data Layer keeps its own copy too; this one is read synchronously and survives the
 * phone being away.
 */
object UsageStore {
    const val PATH = "/meterkat/usage"
    private const val PREFS = "meterkat_usage"

    /** The stored snapshot, or null before the phone has ever sent one. */
    fun load(context: Context): UsageSnapshot? {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val providers = parseProviders(prefs.getString("providers", null)) ?: return null
        return UsageSnapshot(
            providers = providers,
            generatedAt = prefs.getString("generatedAt", null)?.let { runCatching { Instant.parse(it) }.getOrNull() },
            receivedAt = Instant.ofEpochMilli(prefs.getLong("receivedAt", 0L)),
        )
    }

    /** Stores a payload from the phone. Returns the snapshot, or null if the payload is unreadable. */
    fun save(context: Context, rawProviders: String?, generatedAt: String?, now: Instant = Instant.now()): UsageSnapshot? {
        val providers = parseProviders(rawProviders) ?: return null
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString("providers", rawProviders)
            .putString("generatedAt", generatedAt.orEmpty())
            .putLong("receivedAt", now.toEpochMilli())
            .apply()
        return UsageSnapshot(providers, generatedAt?.let { runCatching { Instant.parse(it) }.getOrNull() }, now)
    }

    /** A complication or tile request must answer quickly; past this the stored snapshot is used. */
    private const val DATA_LAYER_TIMEOUT_MS = 2_000L

    /**
     * Reads the Data Layer's copy of the usage, stores it, and returns it; falls back to the stored
     * one when the Data Layer has none, can't be reached, or is slow.
     */
    suspend fun refreshFromDataLayer(context: Context): UsageSnapshot? {
        try {
            val fresh = withTimeoutOrNull(DATA_LAYER_TIMEOUT_MS) {
                Wearable.getDataClient(context).dataItems.await().use { items ->
                    items.firstOrNull { it.uri.path == PATH }?.let { item ->
                        val map = DataMapItem.fromDataItem(item).dataMap
                        val stored = load(context)
                        val generated = map.getString("generatedAt")
                        val generatedAt = generated?.let { runCatching { Instant.parse(it) }.getOrNull() }
                        // Keep the original receive time when the item is the one already stored.
                        val receivedAt = if (stored != null && stored.generatedAt == generatedAt) stored.receivedAt else Instant.now()
                        save(context, map.getString("providers"), generated, now = receivedAt)
                    }
                }
            }
            if (fresh != null) return fresh
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            // No Play services, or the Data Layer failed: use what is stored.
        }
        return load(context)
    }
}
