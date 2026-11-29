package com.sahil.meterkat.update

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build
import androidx.core.content.edit
import com.sahil.meterkat.domain.AvailableUpdate
import com.sahil.meterkat.domain.GitHubRelease
import com.sahil.meterkat.domain.UPDATE_ASSET_NAME
import com.sahil.meterkat.domain.UpdateSelection
import com.sahil.meterkat.domain.WEAR_UPDATE_ASSET_NAME
import java.io.File
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import okhttp3.OkHttpClient
import okhttp3.Request

/** Where an update is, from tapping Update to the system installer. */
sealed interface UpdatePhase {
    data object Idle : UpdatePhase

    /** [fraction] is null while the size is unknown. */
    data class Downloading(val fraction: Float?) : UpdatePhase

    data object Verifying : UpdatePhase

    /** Handed to the system installer, which may ask the user to confirm. */
    data object Installing : UpdatePhase

    /**
     * [refused] is true when the system won't install from this app: installs from it aren't
     * allowed, or there is no installer screen. The Wear OS app then points to installing from
     * the phone.
     */
    data class Failed(val message: String, val refused: Boolean = false) : UpdatePhase
}

/** What one app's updater looks for, and how it says who it is. */
data class UpdaterConfig(
    /** The release asset to install, such as [UPDATE_ASSET_NAME] or [WEAR_UPDATE_ASSET_NAME]. */
    val assetName: String,
    /** The installed version name (the app's `VERSION_NAME`). */
    val installedVersion: String,
    /** Debug builds never check on their own. */
    val debug: Boolean,
    val userAgent: String,
    /**
     * Ask Android 12+ to install without a confirmation screen. It only does so for an app updating
     * itself that holds `UPDATE_PACKAGES_WITHOUT_USER_ACTION`; otherwise it asks as usual.
     */
    val skipUserAction: Boolean = false,
)

/** The application that owns the process's [AppUpdater], so the install receiver can find it. */
interface UpdaterOwner {
    val updater: AppUpdater
}

data class UpdateState(
    /** A newer release with this app's APK, from the last check. Kept across launches. */
    val available: AvailableUpdate? = null,
    val checking: Boolean = false,
    val autoCheck: Boolean = true,
    val phase: UpdatePhase = UpdatePhase.Idle,
    /** The system's install confirmation, waiting for the app to be in front to show it. */
    val confirmation: Intent? = null,
    /** The version whose Usage banner was put off with Later, and when. */
    val laterVersion: String? = null,
    val laterAt: Long = 0,
) {
    /** Whether Usage shows the banner: there is an update, and Later wasn't tapped for it today. */
    fun showBanner(now: Long): Boolean =
        available != null && !(laterVersion == available.version && now - laterAt < LATER_MS)
}

sealed interface CheckOutcome {
    data object UpToDate : CheckOutcome

    data class Found(val update: AvailableUpdate) : CheckOutcome

    data class Failed(val message: String) : CheckOutcome
}

/**
 * Checks GitHub releases for a newer APK of this app ([UpdaterConfig.assetName]), downloads it,
 * checks it is signed with this app's key and hands it to the system installer. One per process,
 * owned by the application ([UpdaterOwner]).
 */
class AppUpdater(
    context: Context,
    private val config: UpdaterConfig,
    private val client: OkHttpClient =
        OkHttpClient.Builder().connectTimeout(15, TimeUnit.SECONDS).readTimeout(30, TimeUnit.SECONDS).build(),
) {
    private val context = context.applicationContext
    private val prefs = this.context.getSharedPreferences("meterkat_updates", Context.MODE_PRIVATE)
    private val json = Json {
        ignoreUnknownKeys = true
        coerceInputValues = true
    }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val checkLock = Mutex()
    private var installJob: Job? = null

    private val mutable =
        MutableStateFlow(
            UpdateState(
                available = saved(),
                autoCheck = prefs.getBoolean(AUTO_KEY, true),
                laterVersion = prefs.getString(LATER_VERSION_KEY, null),
                laterAt = prefs.getLong(LATER_AT_KEY, 0),
            )
        )
    val state: StateFlow<UpdateState> = mutable.asStateFlow()

    private fun saved(): AvailableUpdate? =
        prefs.getString(SAVED_KEY, null)?.let {
            try {
                json.decodeFromString<AvailableUpdate>(it)
            } catch (_: Exception) {
                null
            }
        }?.takeIf { UpdateSelection.stillNewer(it, config.installedVersion) }

    /**
     * The launch check: at most every 12 hours, only when turned on, and never in debug builds so
     * development installs don't nag. Failures stay silent.
     */
    suspend fun checkIfDue(now: Long = System.currentTimeMillis()) {
        if (config.debug || !mutable.value.autoCheck) return
        val last = prefs.getLong(LAST_CHECK_KEY, 0)
        if (now - last in 0 until CHECK_INTERVAL_MS) return
        check(now)
    }

    /** The "Check for updates" row. */
    suspend fun checkNow(): CheckOutcome = check(System.currentTimeMillis())

    private suspend fun check(now: Long): CheckOutcome =
        checkLock.withLock {
            mutable.update { it.copy(checking = true) }
            try {
                val found = UpdateSelection.newest(fetchReleases(), config.installedVersion, config.assetName)
                prefs.edit {
                    putLong(LAST_CHECK_KEY, now)
                    putString(SAVED_KEY, found?.let { json.encodeToString(AvailableUpdate.serializer(), it) })
                }
                mutable.update { it.copy(available = found) }
                found?.let { CheckOutcome.Found(it) } ?: CheckOutcome.UpToDate
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                CheckOutcome.Failed("Couldn't check for updates. Check your connection and try again.")
            } finally {
                mutable.update { it.copy(checking = false) }
            }
        }

    private suspend fun fetchReleases(): List<GitHubRelease> =
        withContext(Dispatchers.IO) {
            val request =
                Request.Builder()
                    .url(RELEASES_URL)
                    .header("Accept", "application/vnd.github+json")
                    .header("X-GitHub-Api-Version", "2022-11-28")
                    .header("User-Agent", config.userAgent)
                    .build()
            client.newCall(request).execute().use { response ->
                if (!response.isSuccessful) throw IOException("GitHub returned HTTP ${response.code}")
                json.decodeFromString<List<GitHubRelease>>(response.body?.string().orEmpty())
            }
        }

    fun setAutoCheck(enabled: Boolean) {
        prefs.edit { putBoolean(AUTO_KEY, enabled) }
        mutable.update { it.copy(autoCheck = enabled) }
    }

    /** Hides the Usage banner for this version for a day. Settings still shows it. */
    fun later(now: Long = System.currentTimeMillis()) {
        val version = mutable.value.available?.version ?: return
        prefs.edit {
            putString(LATER_VERSION_KEY, version)
            putLong(LATER_AT_KEY, now)
        }
        mutable.update { it.copy(laterVersion = version, laterAt = now) }
    }

    /** Clears a failure so the sheet shows the Update button again. */
    fun dismissFailure() {
        mutable.update { if (it.phase is UpdatePhase.Failed) it.copy(phase = UpdatePhase.Idle) else it }
    }

    /** Came back from "Install unknown apps" without allowing it. Shown in the sheet. */
    fun installNotAllowed() = fail("Allow Meterkat to install apps, then tap Try again.", refused = true)

    /** Whether Android lets this app install packages. False until the user allows it in Settings. */
    fun canInstall(): Boolean = context.packageManager.canRequestPackageInstalls()

    /** Downloads [update], checks it, and opens the system installer. The caller checks [canInstall]. */
    fun install(update: AvailableUpdate) {
        if (installJob?.isActive == true) return
        installJob =
            scope.launch {
                try {
                    mutable.update { it.copy(phase = UpdatePhase.Downloading(null)) }
                    val apk = download(update)
                    mutable.update { it.copy(phase = UpdatePhase.Verifying) }
                    withContext(Dispatchers.IO) { ApkCheck.verify(context, apk) }?.let {
                        apk.delete()
                        mutable.update { state -> state.copy(phase = UpdatePhase.Failed(it)) }
                        return@launch
                    }
                    mutable.update { it.copy(phase = UpdatePhase.Installing) }
                    withContext(Dispatchers.IO) { commit(apk) }
                } catch (e: CancellationException) {
                    mutable.update { it.copy(phase = UpdatePhase.Idle) }
                    throw e
                } catch (_: Exception) {
                    mutable.update {
                        it.copy(phase = UpdatePhase.Failed("Couldn't download the update. Check your connection and try again."))
                    }
                }
            }
    }

    /** Stops a download in progress. */
    fun cancel() {
        installJob?.cancel()
    }

    private suspend fun download(update: AvailableUpdate): File =
        withContext(Dispatchers.IO) {
            val folder = File(context.cacheDir, "updates").apply { mkdirs() }
            val target = File(folder, "Meterkat-${update.version}.apk")
            // A finished download of this version is reused, such as after allowing installs.
            folder.listFiles()?.filter { it != target }?.forEach { it.delete() }
            if (update.apkSize > 0 && target.length() == update.apkSize) return@withContext target
            val partial = File(folder, "${target.name}.part")
            val request =
                Request.Builder()
                    .url(update.apkUrl)
                    .header("User-Agent", config.userAgent)
                    .build()
            client.newCall(request).execute().use { response ->
                if (!response.isSuccessful) throw IOException("Download returned HTTP ${response.code}")
                val body = response.body ?: throw IOException("Empty download")
                val total = body.contentLength().takeIf { it > 0 } ?: update.apkSize.takeIf { it > 0 }
                body.byteStream().use { input ->
                    partial.outputStream().use { output ->
                        val buffer = ByteArray(64 * 1024)
                        var copied = 0L
                        var shown = -1
                        while (true) {
                            ensureActive()
                            val read = input.read(buffer)
                            if (read < 0) break
                            output.write(buffer, 0, read)
                            copied += read
                            if (total != null) {
                                val percent = (copied * 100 / total).toInt()
                                if (percent != shown) {
                                    shown = percent
                                    mutable.update { it.copy(phase = UpdatePhase.Downloading(copied.toFloat() / total)) }
                                }
                            }
                        }
                    }
                }
            }
            if (!partial.renameTo(target)) throw IOException("Couldn't save the download")
            target
        }

    private fun commit(apk: File) {
        val installer = context.packageManager.packageInstaller
        val params =
            PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
                setAppPackageName(context.packageName)
                setSize(apk.length())
                if (config.skipUserAction && Build.VERSION.SDK_INT >= 31)
                    setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
            }
        val id = installer.createSession(params)
        installer.openSession(id).use { session ->
            try {
                session.openWrite("base.apk", 0, apk.length()).use { out ->
                    apk.inputStream().use { it.copyTo(out) }
                    session.fsync(out)
                }
                val flags =
                    PendingIntent.FLAG_UPDATE_CURRENT or
                        (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
                val status =
                    PendingIntent.getBroadcast(
                        context,
                        id,
                        Intent(context, UpdateInstallReceiver::class.java).setPackage(context.packageName),
                        flags,
                    )
                session.commit(status.intentSender)
            } catch (e: Exception) {
                session.abandon()
                throw e
            }
        }
    }

    /** A status from the system installer, through [UpdateInstallReceiver]. */
    fun onInstallStatus(status: Int, message: String?, confirmation: Intent?) {
        when (status) {
            PackageInstaller.STATUS_PENDING_USER_ACTION ->
                if (confirmation == null) fail("Couldn't open the installer.", refused = true)
                else mutable.update { it.copy(confirmation = confirmation, phase = UpdatePhase.Installing) }
            // The app is usually stopped and replaced before this arrives.
            PackageInstaller.STATUS_SUCCESS -> mutable.update { it.copy(phase = UpdatePhase.Idle, confirmation = null) }
            PackageInstaller.STATUS_FAILURE_ABORTED -> mutable.update { it.copy(phase = UpdatePhase.Idle, confirmation = null) }
            PackageInstaller.STATUS_FAILURE_STORAGE ->
                fail("Not enough storage to install the update.")
            PackageInstaller.STATUS_FAILURE_CONFLICT, PackageInstaller.STATUS_FAILURE_INCOMPATIBLE ->
                fail("Android couldn't install this update over the current app.")
            PackageInstaller.STATUS_FAILURE_BLOCKED ->
                fail(message?.takeIf { it.isNotBlank() }?.let { "Install failed: $it" } ?: "Install failed.", refused = true)
            else -> fail(message?.takeIf { it.isNotBlank() }?.let { "Install failed: $it" } ?: "Install failed.")
        }
    }

    private fun fail(message: String, refused: Boolean = false) =
        mutable.update { it.copy(phase = UpdatePhase.Failed(message, refused), confirmation = null) }

    /** The confirmation has been opened (or couldn't be); don't open it again. */
    fun confirmationShown(opened: Boolean) {
        if (opened) mutable.update { it.copy(confirmation = null) } else fail("Couldn't open the installer.", refused = true)
    }

    private companion object {
        const val RELEASES_URL = "https://api.github.com/repos/SahilUX/meterkat/releases?per_page=30"
        const val CHECK_INTERVAL_MS = 12 * 60 * 60 * 1000L
        const val AUTO_KEY = "auto_check"
        const val LAST_CHECK_KEY = "last_check"
        const val SAVED_KEY = "available"
        const val LATER_VERSION_KEY = "later_version"
        const val LATER_AT_KEY = "later_at"
    }
}

/** How long Later hides the Usage banner for one version. */
const val LATER_MS = 24 * 60 * 60 * 1000L
