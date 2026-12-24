package com.sahil.meterkat.domain

/** What Android lets one kind of alert do. */
enum class AlertAccess {
    Allowed,
    /** Notifications are off for the whole app. */
    AppOff,
    /** The app may notify, but this alert's channel is off. */
    ChannelOff,
}

/** What an alert switch does next when it is turned on. */
enum class AlertSwitchStep {
    TurnOn,
    /** Show Android's own permission prompt. */
    Ask,
    /** Say why it can't be turned on here, and offer Android's settings. */
    Explain,
    /** The person just said no in Android's prompt. */
    LeaveOff,
}

/** [canAsk]: this Android has a notification permission, and Meterkat doesn't hold it. */
fun alertSwitchStep(access: AlertAccess, canAsk: Boolean): AlertSwitchStep =
    when {
        access == AlertAccess.Allowed -> AlertSwitchStep.TurnOn
        access == AlertAccess.AppOff && canAsk -> AlertSwitchStep.Ask
        else -> AlertSwitchStep.Explain
    }

/**
 * After Android answered a request. A refusal looks the same whether the person tapped "Don't
 * allow" or Android never showed the prompt; it was certainly shown when Android offered a
 * rationale before or after it.
 */
fun alertSwitchStepAfterAsking(
    access: AlertAccess,
    rationaleBefore: Boolean,
    rationaleAfter: Boolean,
): AlertSwitchStep =
    when {
        access == AlertAccess.Allowed -> AlertSwitchStep.TurnOn
        access == AlertAccess.AppOff && (rationaleBefore || rationaleAfter) -> AlertSwitchStep.LeaveOff
        else -> AlertSwitchStep.Explain
    }
