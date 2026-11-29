package com.sahil.meterkat.wear

import android.app.Application
import com.sahil.meterkat.domain.WEAR_UPDATE_ASSET_NAME
import com.sahil.meterkat.update.AppUpdater
import com.sahil.meterkat.update.UpdaterConfig
import com.sahil.meterkat.update.UpdaterOwner

class MeterkatWearApplication : Application(), UpdaterOwner {
    override val updater by lazy {
        AppUpdater(
            this,
            UpdaterConfig(
                assetName = WEAR_UPDATE_ASSET_NAME,
                installedVersion = BuildConfig.VERSION_NAME,
                debug = BuildConfig.DEBUG,
                userAgent = "Meterkat-Wear/${BuildConfig.VERSION_NAME}",
                skipUserAction = true,
            ),
        )
    }
}
