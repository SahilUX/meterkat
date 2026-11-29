package com.sahil.meterkat

import com.sahil.meterkat.domain.*
import com.sahil.meterkat.update.LATER_MS
import com.sahil.meterkat.update.UpdateState
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test

class AppUpdatesTest {
    private fun apk(tag: String) = GitHubAsset(UPDATE_ASSET_NAME, "https://github.com/SahilUX/meterkat/releases/download/$tag/$UPDATE_ASSET_NAME", 1000)

    private fun release(
        tag: String,
        draft: Boolean = false,
        prerelease: Boolean = true,
        assets: List<GitHubAsset> = listOf(apk(tag)),
    ) = GitHubRelease(tag, draft, prerelease, "Notes for $tag", "https://github.com/SahilUX/meterkat/releases/tag/$tag", assets)

    @Test
    fun versionsCompareByNumberNotText() {
        assertTrue(AppVersion.parse("2.10.0")!! > AppVersion.parse("2.9.9")!!)
        assertTrue(AppVersion.parse("2.4.10")!! > AppVersion.parse("2.4.9")!!)
        assertTrue(AppVersion.parse("3.0.0")!! > AppVersion.parse("2.99.99")!!)
        assertEquals(0, AppVersion.parse("2.4.1")!!.compareTo(AppVersion.parse("2.4.1")!!))
    }

    @Test
    fun releaseIsNewerThanItsPreRelease() {
        assertTrue(AppVersion.parse("2.5.0")!! > AppVersion.parse("2.5.0-dev")!!)
        assertTrue(AppVersion.parse("2.5.0-dev")!! > AppVersion.parse("2.4.1")!!)
        assertEquals(AppVersion(2, 5, 0, "beta.1"), AppVersion.parse("2.5.0-beta.1+42"))
    }

    @Test
    fun tagsMustBePlainVxyz() {
        assertEquals(AppVersion(2, 4, 1), AppVersion.fromTag("v2.4.1"))
        assertEquals(AppVersion(2, 10, 0), AppVersion.fromTag("v2.10.0"))
        assertNull(AppVersion.fromTag("2.4.1"))
        assertNull(AppVersion.fromTag("v2.4"))
        assertNull(AppVersion.fromTag("v2.5.0-rc1"))
        assertNull(AppVersion.fromTag("mac-v2.5.0"))
        assertNull(AppVersion.parse("beta"))
    }

    @Test
    fun picksNewestValidReleaseWhateverTheListOrder() {
        val releases = listOf(release("v2.4.1"), release("v2.10.0"), release("v2.9.0"))
        val update = UpdateSelection.newest(releases, "2.4.1")
        assertEquals("2.10.0", update?.version)
        assertEquals("Notes for v2.10.0", update?.notes)
        assertEquals("https://github.com/SahilUX/meterkat/releases/download/v2.10.0/Meterkat-android.apk", update?.apkUrl)
        assertEquals(1000L, update?.apkSize)
    }

    @Test
    fun skipsDrafts() {
        val releases = listOf(release("v2.6.0", draft = true), release("v2.5.0"))
        assertEquals("2.5.0", UpdateSelection.newest(releases, "2.4.1")?.version)
    }

    @Test
    fun skipsReleasesWithoutThePhoneApk() {
        val macOnly = release("v2.6.0", assets = listOf(GitHubAsset("Meterkat.dmg", "https://example.com/Meterkat.dmg", 5)))
        val wearOnly = release("v2.5.1", assets = listOf(GitHubAsset("Meterkat-wear.apk", "https://example.com/w.apk", 5)))
        val renamed = release("v2.5.2", assets = listOf(GitHubAsset("meterkat-android.apk", "https://example.com/m.apk", 5)))
        val releases = listOf(macOnly, wearOnly, renamed, release("v2.5.0"))
        assertEquals("2.5.0", UpdateSelection.newest(releases, "2.4.1")?.version)
    }

    @Test
    fun skipsOddTagsAndPlainHttpAssets() {
        val insecure = release("v2.7.0", assets = listOf(GitHubAsset(UPDATE_ASSET_NAME, "http://example.com/a.apk", 5)))
        val releases = listOf(release("v3.0.0-rc1"), release("nightly"), insecure, release("v2.5.0"))
        assertEquals("2.5.0", UpdateSelection.newest(releases, "2.4.1")?.version)
    }

    @Test
    fun countsPreReleasesAndFullReleasesAlike() {
        val releases = listOf(release("v2.5.0", prerelease = false), release("v2.6.0", prerelease = true))
        assertEquals("2.6.0", UpdateSelection.newest(releases, "2.4.1")?.version)
    }

    @Test
    fun nothingWhenUpToDateOrAhead() {
        val releases = listOf(release("v2.4.1"), release("v2.4.0"))
        assertNull(UpdateSelection.newest(releases, "2.4.1"))
        assertNull(UpdateSelection.newest(releases, "2.5.0"))
        assertNull(UpdateSelection.newest(emptyList(), "2.4.1"))
        // A dev build of the same number is behind the release.
        assertEquals("2.4.1", UpdateSelection.newest(releases, "2.4.1-dev")?.version)
    }

    @Test
    fun nothingWhenTheInstalledVersionCantBeRead() {
        assertNull(UpdateSelection.newest(listOf(release("v9.0.0")), "dev"))
    }

    @Test
    fun savedUpdateIsDroppedOnceInstalled() {
        val update = UpdateSelection.newest(listOf(release("v2.5.0")), "2.4.1")!!
        assertTrue(UpdateSelection.stillNewer(update, "2.4.1"))
        assertFalse(UpdateSelection.stillNewer(update, "2.5.0"))
        assertFalse(UpdateSelection.stillNewer(update, "2.6.0"))
    }

    @Test
    fun parsesTheGitHubResponse() {
        val body =
            """
            [{"tag_name":"v2.5.0","draft":false,"prerelease":true,"body":null,"html_url":"https://github.com/SahilUX/meterkat/releases/tag/v2.5.0",
              "name":"Meterkat v2.5.0","assets":[{"name":"Meterkat-wear.apk","browser_download_url":"https://github.com/w","size":7},
              {"name":"Meterkat-android.apk","browser_download_url":"https://github.com/a","size":9,"content_type":"application/vnd.android.package-archive"}]},
             {"tag_name":"v2.4.1","draft":false,"prerelease":true,"body":"Old","assets":[]}]
            """
        val releases = Json { ignoreUnknownKeys = true; coerceInputValues = true }.decodeFromString<List<GitHubRelease>>(body)
        val update = UpdateSelection.newest(releases, "2.4.1")!!
        assertEquals("2.5.0", update.version)
        assertEquals("", update.notes)
        assertEquals("https://github.com/a", update.apkUrl)
        assertEquals(9L, update.apkSize)
    }

    @Test
    fun releaseNotesBecomePlainBlocks() {
        val body =
            """
            Android and Wear OS update. The Mac app is **unchanged**.

            **Wear OS**
            - Watch-face complications: a ring and a `short` text.
            * A [Tile](https://example.com) with your top limits.

            ## What's Changed
            <!-- generated -->
            + Fix by @someone in https://github.com/SahilUX/meterkat/pull/20
            Install over v2.4.0.
            Both APKs are signed with the same key.
            """.trimIndent()
        assertEquals(
            listOf(
                NoteBlock.Paragraph("Android and Wear OS update. The Mac app is unchanged."),
                NoteBlock.Heading("Wear OS"),
                NoteBlock.Bullet("Watch-face complications: a ring and a short text."),
                NoteBlock.Bullet("A Tile with your top limits."),
                NoteBlock.Heading("What's Changed"),
                NoteBlock.Bullet("Fix by @someone in https://github.com/SahilUX/meterkat/pull/20"),
                NoteBlock.Paragraph("Install over v2.4.0. Both APKs are signed with the same key."),
            ),
            ReleaseNotes.parse(body),
        )
        assertEquals(emptyList<NoteBlock>(), ReleaseNotes.parse("  \n\n"))
    }

    @Test
    fun signaturesMustMatchTheInstalledKey() {
        assertTrue(UpdateSignature.matches(setOf("aa"), setOf("aa")))
        assertFalse(UpdateSignature.matches(setOf("aa"), setOf("bb")))
        // A rotated key that lists the installed one in its history.
        assertTrue(UpdateSignature.matches(setOf("aa"), setOf("bb"), listOf("aa", "bb")))
        assertFalse(UpdateSignature.matches(setOf("aa"), setOf("bb"), listOf("cc", "bb")))
        // Nothing read on either side never counts as a match.
        assertFalse(UpdateSignature.matches(emptySet(), emptySet()))
        assertFalse(UpdateSignature.matches(setOf("aa"), emptySet(), listOf("aa")))
        // Several signers must all match.
        assertFalse(UpdateSignature.matches(setOf("aa", "bb"), setOf("aa")))
        assertTrue(UpdateSignature.matches(setOf("aa", "bb"), setOf("bb", "aa")))
    }

    @Test
    fun laterHidesTheBannerForThatVersionForADay() {
        val update = AvailableUpdate("2.5.0", "", "https://github.com/a", 1)
        val now = 1_000_000_000L
        assertFalse(UpdateState().showBanner(now))
        assertTrue(UpdateState(available = update).showBanner(now))
        val later = UpdateState(available = update, laterVersion = "2.5.0", laterAt = now)
        assertFalse(later.showBanner(now + LATER_MS - 1))
        assertTrue(later.showBanner(now + LATER_MS))
        // A newer version brings the banner back at once.
        assertTrue(later.copy(available = update.copy(version = "2.6.0")).showBanner(now + 1))
    }
}
