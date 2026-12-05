package com.sahil.meterkat.wear

import android.content.Intent
import android.content.pm.PackageInstaller
import androidx.test.core.app.ApplicationProvider
import com.sahil.meterkat.domain.WEAR_UPDATE_ASSET_NAME
import com.sahil.meterkat.update.AppUpdater
import com.sahil.meterkat.update.UpdatePhase
import com.sahil.meterkat.update.UpdaterConfig
import com.sahil.meterkat.wear.update.WearUpdateText
import com.sahil.meterkat.wear.update.WearUpdateView
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class WearUpdateTest {
    private fun updater() =
        AppUpdater(
            ApplicationProvider.getApplicationContext(),
            UpdaterConfig(WEAR_UPDATE_ASSET_NAME, "2.4.1", debug = false, userAgent = "test", skipUserAction = true),
        )

    @Test
    fun phasesMapToWatchScreens() {
        assertEquals(WearUpdateView.Offer, WearUpdateText.view(UpdatePhase.Idle))
        assertEquals(WearUpdateView.Progress("Checking the download…", null, false), WearUpdateText.view(UpdatePhase.Verifying))
        assertEquals(WearUpdateView.Progress("Downloading 42%", 0.42f, true), WearUpdateText.view(UpdatePhase.Downloading(0.42f)))
        assertEquals(WearUpdateView.Progress("Downloading…", null, true), WearUpdateText.view(UpdatePhase.Downloading(null)))
        assertEquals(WearUpdateView.Progress("Installing…", null, false), WearUpdateText.view(UpdatePhase.Installing))
        assertEquals(WearUpdateView.Error("No network"), WearUpdateText.view(UpdatePhase.Failed("No network")))
        assertEquals(WearUpdateView.InstallFromPhone, WearUpdateText.view(UpdatePhase.Failed("No", refused = true)))
    }

    @Test
    fun notesAreShortPlainLines() {
        val body = "## Wear OS\n- Updates itself from GitHub.\n- A **new** tile.\n\nInstall over v2.4.1."
        assertEquals("• Updates itself from GitHub.\n• A new tile.\nInstall over v2.4.1.", WearUpdateText.notes(body))
        assertEquals("", WearUpdateText.notes("  \n"))
        val long = WearUpdateText.notes("word ".repeat(100), maxChars = 50)
        assertTrue(long, long.length <= 51 && long.endsWith("word…"))
    }

    @Test
    fun installsTheSystemRefusesPointToThePhone() {
        val updater = updater()
        updater.installNotAllowed()
        assertEquals(WearUpdateView.InstallFromPhone, WearUpdateText.view(updater.state.value.phase))

        updater.dismissFailure()
        updater.onInstallStatus(PackageInstaller.STATUS_FAILURE_BLOCKED, "blocked", null)
        assertEquals(WearUpdateView.InstallFromPhone, WearUpdateText.view(updater.state.value.phase))

        // Asked to confirm, but no confirmation screen came with it.
        updater.dismissFailure()
        updater.onInstallStatus(PackageInstaller.STATUS_PENDING_USER_ACTION, null, null)
        assertEquals(WearUpdateView.InstallFromPhone, WearUpdateText.view(updater.state.value.phase))

        // A confirmation the watch can't open.
        updater.dismissFailure()
        updater.onInstallStatus(PackageInstaller.STATUS_PENDING_USER_ACTION, null, Intent("confirm"))
        assertEquals(UpdatePhase.Installing, updater.state.value.phase)
        updater.confirmationShown(false)
        assertEquals(WearUpdateView.InstallFromPhone, WearUpdateText.view(updater.state.value.phase))
    }

    @Test
    fun ordinaryFailuresStayRetryable() {
        val updater = updater()
        updater.onInstallStatus(PackageInstaller.STATUS_FAILURE_STORAGE, null, null)
        assertEquals(WearUpdateView.Error("Not enough storage to install the update."), WearUpdateText.view(updater.state.value.phase))
        updater.onInstallStatus(PackageInstaller.STATUS_FAILURE_ABORTED, null, null)
        assertEquals(UpdatePhase.Idle, updater.state.value.phase)
    }
}
