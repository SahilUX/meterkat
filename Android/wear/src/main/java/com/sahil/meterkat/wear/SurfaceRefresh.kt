package com.sahil.meterkat.wear

import android.content.ComponentName
import android.content.Context
import androidx.wear.tiles.TileService
import androidx.wear.watchface.complications.datasource.ComplicationDataSourceUpdateRequester
import com.sahil.meterkat.wear.complication.UsageComplicationService
import com.sahil.meterkat.wear.tile.UsageTileService

/** Asks the watch to redraw every Meterkat complication and the tile. */
object SurfaceRefresh {
    fun requestAll(context: Context) {
        runCatching {
            ComplicationDataSourceUpdateRequester.create(
                context, ComponentName(context, UsageComplicationService::class.java),
            ).requestUpdateAll()
        }
        runCatching { TileService.getUpdater(context).requestUpdate(UsageTileService::class.java) }
    }
}
