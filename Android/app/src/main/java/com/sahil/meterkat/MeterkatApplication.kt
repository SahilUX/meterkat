package com.sahil.meterkat

import android.app.Application
import com.sahil.meterkat.background.RefreshWorker
import com.sahil.meterkat.data.MeterkatRepository
import com.sahil.meterkat.domain.UPDATE_ASSET_NAME
import com.sahil.meterkat.update.AppUpdater
import com.sahil.meterkat.update.UpdaterConfig
import com.sahil.meterkat.update.UpdaterOwner
import kotlinx.coroutines.*

class MeterkatApplication : Application(), UpdaterOwner {
    val repository by lazy { MeterkatRepository(this) }
    override val updater by lazy {
        AppUpdater(
            this,
            UpdaterConfig(
                assetName = UPDATE_ASSET_NAME,
                installedVersion = BuildConfig.VERSION_NAME,
                debug = BuildConfig.DEBUG,
                userAgent = "Meterkat-Android/${BuildConfig.VERSION_NAME}",
            ),
        )
    }

    override fun onCreate() {
        super.onCreate()
        CoroutineScope(SupervisorJob() + Dispatchers.IO).launch {
            repository.initialize()
            if (repository.state.value.clients.isNotEmpty())
                RefreshWorker.schedule(this@MeterkatApplication)
        }
    }
}
