package com.sahil.meterkat.domain

import com.sahil.meterkat.model.MeterkatState
import com.sahil.meterkat.model.ProviderPreferences
import com.sahil.meterkat.model.UsagePreferences
import com.sahil.meterkat.model.providerNames

/** The steps of the first-run walkthrough: the same ones, in the same order, as the iPhone app. */
enum class OnboardingStep {
    Welcome,
    Companion,
    Pair,
    Notifications,
    Providers,
    /** The first reading: the instrument with the paired computer's numbers. */
    Reading,
}

/** Android asks for the notification permission at run time from Android 13 (API 33). */
const val NOTIFICATION_PERMISSION_SDK = 33

/**
 * The steps to show on a phone running API level [sdk]. Before Android 13 notifications need no
 * permission, so the Notifications step skips itself.
 */
fun onboardingSteps(sdk: Int): List<OnboardingStep> =
    OnboardingStep.entries.filter {
        it != OnboardingStep.Notifications || sdk >= NOTIFICATION_PERMISSION_SDK
    }

/** The step after [step], or null on the last one. */
fun List<OnboardingStep>.after(step: OnboardingStep): OnboardingStep? =
    getOrNull(indexOf(step) + 1)

/** The step before [step], or null on the first one. */
fun List<OnboardingStep>.before(step: OnboardingStep): OnboardingStep? =
    getOrNull(indexOf(step) - 1)

/** Where the notification permission stands. */
enum class NotificationStatus {
    NotDetermined,
    Allowed,
    Denied,
}

/**
 * The footer's main button. The same wording as the iPhone app. Until a computer is [paired] the
 * Pair step's button scans the pairing code; afterwards it continues.
 */
fun primaryTitle(step: OnboardingStep, notifications: NotificationStatus, paired: Boolean = true): String =
    when {
        step == OnboardingStep.Welcome -> "Get started"
        step == OnboardingStep.Pair && !paired -> "Scan pairing code"
        step == OnboardingStep.Notifications && notifications == NotificationStatus.NotDetermined ->
            "Allow notifications"
        step == OnboardingStep.Reading -> "Open Meterkat"
        else -> "Continue"
    }

/** The text button under it, or null when there is none. */
fun secondaryTitle(
    step: OnboardingStep,
    paired: Boolean,
    notifications: NotificationStatus,
): String? =
    when {
        step == OnboardingStep.Pair && !paired -> "Skip for now"
        step == OnboardingStep.Notifications && notifications == NotificationStatus.NotDetermined ->
            "Not now"
        else -> null
    }

/** Whether the computer reports [id] as signed in, whatever its plan or its last fetch's outcome. */
fun isSignedIn(id: String, state: MeterkatState): Boolean =
    state.providers.any { it.id == id && it.status != "not_signed_in" }

/** Whether any paired computer has reported usage yet. */
fun hasUsage(state: MeterkatState): Boolean = state.clients.any { it.snapshot != null }

/**
 * Providers on the Providers step, split into the ones the computer is signed in to (full cards)
 * and the rest (one short list). Before the first fetch everything is a full card.
 */
fun splitProviders(state: MeterkatState): Pair<List<String>, List<String>> {
    val all = providerNames.keys.toList()
    if (!hasUsage(state)) return all to emptyList()
    val signedIn = all.filter { isSignedIn(it, state) }
    return signedIn to all.filter { it !in signedIn }
}

/**
 * Turns on the providers the paired computer has usage for, and off the ones it isn't signed in
 * to, has no plan for or doesn't report. A provider whose fetch failed stays on: the error is
 * usually transient. Returns null when nothing should change: no usage yet, or the user already
 * changed a provider setting. This runs once per walkthrough, as on the iPhone.
 */
fun presetProviders(state: MeterkatState): UsagePreferences? {
    if (!hasUsage(state) || state.preferences.providers.isNotEmpty()) return null
    return state.preferences.copy(
        providers =
            providerNames.keys.associateWith { id ->
                ProviderPreferences(
                    enabled = state.providers.any { it.id == id && (it.status == "ok" || it.status == "error") }
                )
            }
    )
}

/** The reset-reminder chips of a provider: its window ids and their short names. */
fun resetChips(id: String): List<Pair<String, String>> =
    com.sahil.meterkat.model.providerSlots[id].orEmpty().map { it to chipTitle(it) }

fun chipTitle(window: String): String =
    when (window) {
        "five_hour" -> "5h"
        "weekly" -> "Weekly"
        "weekly_fable" -> "Fable"
        "monthly" -> "Monthly"
        "daily" -> "Daily"
        else -> window.replace('_', ' ').replaceFirstChar(Char::uppercase)
    }
