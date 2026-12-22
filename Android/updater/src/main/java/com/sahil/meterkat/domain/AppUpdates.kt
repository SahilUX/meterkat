package com.sahil.meterkat.domain

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** The APK the phone app updates from. The release workflow uploads it under this exact name. */
const val UPDATE_ASSET_NAME = "Meterkat-android.apk"

/** The APK the Wear OS app updates from, uploaded next to the phone APK. */
const val WEAR_UPDATE_ASSET_NAME = "Meterkat-wear.apk"

/** A version as `major.minor.patch`, with an optional pre-release part (`2.5.0-dev`). */
data class AppVersion(val major: Int, val minor: Int, val patch: Int, val preRelease: String? = null) :
    Comparable<AppVersion> {
    override fun compareTo(other: AppVersion): Int =
        compareValuesBy(this, other, { it.major }, { it.minor }, { it.patch }).takeIf { it != 0 }
            // A release is newer than any pre-release of the same number.
            ?: when {
                preRelease == other.preRelease -> 0
                preRelease == null -> 1
                other.preRelease == null -> -1
                else -> preRelease.compareTo(other.preRelease)
            }

    override fun toString() = "$major.$minor.$patch" + (preRelease?.let { "-$it" } ?: "")

    companion object {
        private val name = Regex("""^(\d{1,6})\.(\d{1,6})\.(\d{1,6})(?:-([0-9A-Za-z.-]+))?(?:\+.*)?$""")
        private val tag = Regex("""^v(\d{1,6})\.(\d{1,6})\.(\d{1,6})$""")

        /** An installed version name, such as `BuildConfig.VERSION_NAME`. */
        fun parse(value: String): AppVersion? =
            name.matchEntire(value.trim())?.destructured?.let { (major, minor, patch, pre) ->
                AppVersion(major.toInt(), minor.toInt(), patch.toInt(), pre.ifEmpty { null })
            }

        /** A release tag. Only plain `vX.Y.Z` tags are releases the app updates to. */
        fun fromTag(value: String): AppVersion? =
            tag.matchEntire(value)?.destructured?.let { (major, minor, patch) ->
                AppVersion(major.toInt(), minor.toInt(), patch.toInt())
            }
    }
}

/** The fields of a GitHub release that the updater reads. */
@Serializable
data class GitHubRelease(
    @SerialName("tag_name") val tag: String = "",
    val draft: Boolean = false,
    val prerelease: Boolean = false,
    val body: String? = null,
    @SerialName("html_url") val page: String? = null,
    val assets: List<GitHubAsset> = emptyList(),
)

@Serializable
data class GitHubAsset(
    val name: String = "",
    @SerialName("browser_download_url") val url: String = "",
    val size: Long = 0,
)

/** A release that is newer than the installed app and has its APK. */
@Serializable
data class AvailableUpdate(
    val version: String,
    val notes: String,
    val apkUrl: String,
    val apkSize: Long,
    val page: String? = null,
) {
    val parsedVersion: AppVersion?
        get() = AppVersion.parse(version)
}

object UpdateSelection {
    /**
     * The newest release that is published (not a draft), tagged `vX.Y.Z` and carries an asset
     * named exactly [asset] (the phone APK unless told otherwise), when it is newer than [installed].
     * Pre-releases count: a release is one until the Mac build is added to it. Null when the installed version can't be read, so a build with an odd name
     * never offers an update.
     */
    fun newest(releases: List<GitHubRelease>, installed: String, asset: String = UPDATE_ASSET_NAME): AvailableUpdate? {
        val current = AppVersion.parse(installed) ?: return null
        return releases
            .asSequence()
            .filter { !it.draft }
            .mapNotNull { release ->
                val version = AppVersion.fromTag(release.tag) ?: return@mapNotNull null
                val apk =
                    release.assets.firstOrNull { it.name == asset && it.url.startsWith("https://") }
                        ?: return@mapNotNull null
                version to AvailableUpdate(version.toString(), release.body.orEmpty().trim(), apk.url, apk.size, release.page)
            }
            .maxByOrNull { it.first }
            ?.takeIf { it.first > current }
            ?.second
    }

    /** Whether a saved update is still newer than the installed app (it isn't once installed). */
    fun stillNewer(update: AvailableUpdate, installed: String): Boolean {
        val current = AppVersion.parse(installed) ?: return false
        val offered = update.parsedVersion ?: return false
        return offered > current
    }
}

/** A line of release notes. */
sealed interface NoteBlock {
    val text: String

    data class Heading(override val text: String) : NoteBlock

    data class Bullet(override val text: String) : NoteBlock

    data class Paragraph(override val text: String) : NoteBlock
}

object ReleaseNotes {
    private val link = Regex("""\[([^\]]+)]\([^)]+\)""")
    private val bold = Regex("""\*\*(.+?)\*\*|__(.+?)__""")
    private val code = Regex("""`([^`]+)`""")

    /**
     * GitHub release notes as plain blocks: headings (`#` lines, or a line that is all bold),
     * bullets (`-`, `*` or `+`), and paragraphs. Links keep their text, and bold and code marks
     * are dropped. HTML comments and blank lines are skipped.
     */
    fun parse(body: String): List<NoteBlock> {
        val blocks = mutableListOf<NoteBlock>()
        val paragraph = StringBuilder()
        fun flush() {
            if (paragraph.isNotBlank()) blocks += NoteBlock.Paragraph(paragraph.toString().trim())
            paragraph.clear()
        }
        val text = body.replace("\r\n", "\n").replace(Regex("""<!--.*?-->""", RegexOption.DOT_MATCHES_ALL), "")
        for (raw in text.lines()) {
            val line = raw.trim()
            when {
                line.isEmpty() -> flush()
                line.startsWith("#") -> {
                    flush()
                    inline(line.trimStart('#')).takeIf { it.isNotEmpty() }?.let { blocks += NoteBlock.Heading(it) }
                }
                Regex("""^(\*\*.+\*\*|__.+__):?$""").matches(line) -> {
                    flush()
                    blocks += NoteBlock.Heading(inline(line).removeSuffix(":"))
                }
                Regex("""^[-*+]\s+.*""").matches(line) -> {
                    flush()
                    blocks += NoteBlock.Bullet(inline(line.drop(1)))
                }
                else -> paragraph.append(if (paragraph.isEmpty()) "" else " ").append(inline(line))
            }
        }
        flush()
        return blocks
    }

    private fun inline(value: String): String =
        value
            .replace(link) { it.groupValues[1] }
            .replace(bold) { it.groupValues[1].ifEmpty { it.groupValues[2] } }
            .replace(code) { it.groupValues[1] }
            .trim()
}

object UpdateSignature {
    /**
     * Whether a downloaded APK is signed by the installed app's key. [installed] and
     * [downloadCurrent] are the SHA-256 digests of each one's current signers;
     * [downloadHistory] is the download's signing history (key rotation), oldest first.
     * The signers must match exactly, or the download must list the installed key in its
     * history (a rotated key). Nothing signed, nothing installed: no match.
     */
    fun matches(installed: Set<String>, downloadCurrent: Set<String>, downloadHistory: List<String> = emptyList()): Boolean {
        if (installed.isEmpty() || downloadCurrent.isEmpty()) return false
        if (installed == downloadCurrent) return true
        return installed.size == 1 && downloadCurrent.size == 1 && installed.single() in downloadHistory
    }
}
