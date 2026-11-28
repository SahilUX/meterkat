package com.sahil.meterkat.wear

import com.google.android.gms.wearable.DataEvent
import com.google.android.gms.wearable.DataEventBuffer
import com.google.android.gms.wearable.DataMapItem
import com.google.android.gms.wearable.WearableListenerService

/**
 * Gets new usage from the phone while the app is closed: stores it, then redraws every
 * complication and the tile.
 */
class UsageSyncService : WearableListenerService() {
    override fun onDataChanged(events: DataEventBuffer) {
        events.filter { it.type == DataEvent.TYPE_CHANGED && it.dataItem.uri.path == UsageStore.PATH }
            .forEach { event ->
                val map = DataMapItem.fromDataItem(event.dataItem).dataMap
                if (UsageStore.save(this, map.getString("providers"), map.getString("generatedAt")) != null) {
                    SurfaceRefresh.requestAll(this)
                }
            }
    }
}
