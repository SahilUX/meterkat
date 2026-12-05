package com.sahil.meterkat.wear.tile

import androidx.concurrent.futures.CallbackToFutureAdapter
import androidx.wear.protolayout.ResourceBuilders
import androidx.wear.protolayout.TimelineBuilders
import androidx.wear.tiles.RequestBuilders
import androidx.wear.tiles.TileBuilders
import androidx.wear.tiles.TileService
import com.google.common.util.concurrent.ListenableFuture
import com.sahil.meterkat.wear.MainActivity
import com.sahil.meterkat.wear.UsageStore
import com.sahil.meterkat.wear.WatchUsageLogic
import java.time.Instant
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/** The Meterkat tile: the top three limits as tinted bars with reset countdowns. */
class UsageTileService : TileService() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    override fun onTileRequest(requestParams: RequestBuilders.TileRequest): ListenableFuture<TileBuilders.Tile> =
        CallbackToFutureAdapter.getFuture { completer ->
            scope.launch {
                runCatching {
                    val now = Instant.now()
                    val model = WatchUsageLogic.tile(UsageStore.refreshFromDataLayer(this@UsageTileService), now)
                    val width = requestParams.deviceConfiguration.screenWidthDp.toFloat()
                    val layout = TileLayouts.layout(model, now, width, packageName, MainActivity::class.java.name)
                    TileBuilders.Tile.Builder()
                        .setResourcesVersion(RESOURCES_VERSION)
                        .setFreshnessIntervalMillis(freshness(model, now))
                        .setTileTimeline(TimelineBuilders.Timeline.fromLayoutElement(layout))
                        .build()
                }.fold(completer::set, completer::setException)
            }
            "meterkat-tile"
        }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    override fun onTileResourcesRequest(requestParams: RequestBuilders.ResourcesRequest): ListenableFuture<ResourceBuilders.Resources> =
        CallbackToFutureAdapter.getFuture { completer ->
            completer.set(ResourceBuilders.Resources.Builder().setVersion(RESOURCES_VERSION).build())
            "meterkat-tile-resources"
        }

    /** Every 15 minutes, or just after the next shown reset if that comes first, so a
     *  countdown never runs past its reset (it then reads "Reset time unavailable"). */
    private fun freshness(model: WatchUsageLogic.TileModel?, now: Instant): Long {
        val nextReset = model?.rows?.mapNotNull { it.resetAt }?.minOrNull()
            ?: return FRESHNESS_MILLIS
        val untilReset = java.time.Duration.between(now, nextReset).toMillis() + 5_000
        return untilReset.coerceIn(60_000L, FRESHNESS_MILLIS)
    }

    private companion object {
        const val RESOURCES_VERSION = "1"
        /** Redraw every 15 minutes between phone syncs, so countdowns and stale marks stay right. */
        const val FRESHNESS_MILLIS = 15 * 60 * 1000L
    }
}
