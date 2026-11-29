package com.sahil.meterkat.update

import com.sahil.meterkat.domain.GitHubAsset
import com.sahil.meterkat.domain.GitHubRelease
import com.sahil.meterkat.domain.UPDATE_ASSET_NAME
import com.sahil.meterkat.domain.UpdateSelection
import com.sahil.meterkat.domain.WEAR_UPDATE_ASSET_NAME
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class WearAssetSelectionTest {
    private fun asset(name: String, tag: String) =
        GitHubAsset(name, "https://github.com/SahilUX/meterkat/releases/download/$tag/$name", 10)

    private fun release(tag: String, vararg names: String) =
        GitHubRelease(tag, prerelease = true, body = "Notes", assets = names.map { asset(it, tag) })

    @Test
    fun eachAppPicksItsOwnApk() {
        val releases = listOf(release("v2.5.0", UPDATE_ASSET_NAME, WEAR_UPDATE_ASSET_NAME))
        assertEquals(
            "https://github.com/SahilUX/meterkat/releases/download/v2.5.0/Meterkat-wear.apk",
            UpdateSelection.newest(releases, "2.4.1", WEAR_UPDATE_ASSET_NAME)?.apkUrl,
        )
        assertEquals(
            "https://github.com/SahilUX/meterkat/releases/download/v2.5.0/Meterkat-android.apk",
            UpdateSelection.newest(releases, "2.4.1")?.apkUrl,
        )
    }

    @Test
    fun watchSkipsReleasesWithoutTheWearApk() {
        val phoneOnly = release("v2.6.0", UPDATE_ASSET_NAME)
        val renamed = release("v2.5.2", "meterkat-wear.apk", "Meterkat-wear.apk.sha256")
        val releases = listOf(phoneOnly, renamed, release("v2.5.0", WEAR_UPDATE_ASSET_NAME))
        assertEquals("2.5.0", UpdateSelection.newest(releases, "2.4.1", WEAR_UPDATE_ASSET_NAME)?.version)
        assertNull(UpdateSelection.newest(listOf(phoneOnly), "2.4.1", WEAR_UPDATE_ASSET_NAME))
    }
}
