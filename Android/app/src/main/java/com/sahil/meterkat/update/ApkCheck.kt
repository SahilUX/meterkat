package com.sahil.meterkat.update

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.os.Build
import androidx.core.content.IntentCompat
import androidx.core.content.pm.PackageInfoCompat
import com.sahil.meterkat.MeterkatApplication
import com.sahil.meterkat.domain.UpdateSignature
import java.io.File
import java.security.MessageDigest

/** Checks a downloaded APK before it goes to the system installer. */
object ApkCheck {
    /** Null when [apk] is a newer Meterkat signed with this app's key; otherwise why not. */
    fun verify(context: Context, apk: File): String? {
        val pm = context.packageManager
        val download = archive(pm, apk) ?: return "The download isn't a valid app."
        if (download.packageName != context.packageName) return "The download is a different app, so it wasn't installed."
        val installed = installed(pm, context.packageName)
        val current = signers(installed)
        val offered = signers(download)
        if (!UpdateSignature.matches(current.first, offered.first, offered.second))
            return "The download isn't signed with Meterkat's key, so it wasn't installed."
        if (PackageInfoCompat.getLongVersionCode(download) <= PackageInfoCompat.getLongVersionCode(installed))
            return "The download isn't newer than this app."
        return null
    }

    @Suppress("DEPRECATION")
    private fun archive(pm: PackageManager, apk: File): PackageInfo? {
        val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES
        val info = pm.getPackageArchiveInfo(apk.path, flags)
        // Some Android versions leave signingInfo out for an archive; the older field still has it.
        if (Build.VERSION.SDK_INT >= 28 && info != null && info.signingInfo == null)
            return pm.getPackageArchiveInfo(apk.path, PackageManager.GET_SIGNATURES)
        return info
    }

    @Suppress("DEPRECATION")
    private fun installed(pm: PackageManager, name: String): PackageInfo =
        pm.getPackageInfo(
            name,
            if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES,
        )

    /** The SHA-256 digests of the current signers, and of the signing history (key rotation). */
    @Suppress("DEPRECATION")
    private fun signers(info: PackageInfo): Pair<Set<String>, List<String>> {
        if (Build.VERSION.SDK_INT >= 28) {
            info.signingInfo?.let { signing ->
                val current = signing.apkContentsSigners.orEmpty().map(::digest).toSet()
                val history =
                    if (signing.hasMultipleSigners()) emptyList()
                    else signing.signingCertificateHistory.orEmpty().map(::digest)
                return current to history
            }
        }
        return info.signatures.orEmpty().map(::digest).toSet() to emptyList()
    }

    private fun digest(signature: Signature): String =
        MessageDigest.getInstance("SHA-256").digest(signature.toByteArray()).joinToString("") { "%02x".format(it) }
}

/** Gets the system installer's answers for an update session. */
class UpdateInstallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val updater = (context.applicationContext as MeterkatApplication).updater
        updater.onInstallStatus(
            intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE),
            intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE),
            IntentCompat.getParcelableExtra(intent, Intent.EXTRA_INTENT, Intent::class.java),
        )
    }
}
