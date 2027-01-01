package com.sahil.meterkat.wear.complication

import android.app.PendingIntent
import android.content.Intent
import android.graphics.drawable.Icon
import androidx.wear.watchface.complications.data.ComplicationData
import androidx.wear.watchface.complications.data.ComplicationType
import androidx.wear.watchface.complications.data.CountDownTimeReference
import androidx.wear.watchface.complications.data.LongTextComplicationData
import androidx.wear.watchface.complications.data.MonochromaticImage
import androidx.wear.watchface.complications.data.PlainComplicationText
import androidx.wear.watchface.complications.data.RangedValueComplicationData
import androidx.wear.watchface.complications.data.ShortTextComplicationData
import androidx.wear.watchface.complications.data.TimeDifferenceComplicationText
import androidx.wear.watchface.complications.data.TimeDifferenceStyle
import androidx.wear.watchface.complications.datasource.ComplicationRequest
import androidx.wear.watchface.complications.datasource.SuspendingComplicationDataSourceService
import com.sahil.meterkat.wear.MainActivity
import com.sahil.meterkat.wear.UsageStore
import com.sahil.meterkat.wear.WatchUsageLogic
import com.sahil.meterkat.wear.WatchUsageLogic.ComplicationModel
import com.sahil.meterkat.wear.providerIcon
import java.time.Instant
import java.util.concurrent.TimeUnit

/**
 * Meterkat usage as a watch-face complication: a ring (RANGED_VALUE), short text and long text,
 * all for the most-used limit the phone last sent.
 */
class UsageComplicationService : SuspendingComplicationDataSourceService() {

    override fun getPreviewData(type: ComplicationType): ComplicationData? {
        val preview = ComplicationModel(
            providerId = "claude", providerName = "Claude", percent = 32, percentText = "32%",
            title = "Claude 5h", limitTitle = "5h", resetAt = null, stale = false,
        )
        return build(type, preview, longText = "Claude 5h 32% · resets 2h 14m", resetPrefix = null, resetAt = null)
    }

    override suspend fun onComplicationRequest(request: ComplicationRequest): ComplicationData? {
        val now = Instant.now()
        val snapshot = UsageStore.refreshFromDataLayer(this) ?: return noData(request.complicationType)
        val model = WatchUsageLogic.complicationFor(snapshot, now) ?: return noData(request.complicationType)
        val long = WatchUsageLogic.longText(model, snapshot, now)
        return build(request.complicationType, model, long.text, long.prefix, long.countdownTo)
    }

    private fun tap(): PendingIntent = PendingIntent.getActivity(
        this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE,
    )

    private fun build(
        type: ComplicationType,
        model: ComplicationModel,
        longText: String,
        resetPrefix: String?,
        resetAt: Instant?,
    ): ComplicationData? {
        val description = PlainComplicationText.Builder(
            listOfNotNull(model.providerName, model.account?.spoken?.let { "$it," }).joinToString(", ") + " ${model.limitTitle} usage, ${model.percent} percent" +
                if (model.stale) ", out of date" else "",
        ).build()
        val icon = MonochromaticImage.Builder(Icon.createWithResource(this, providerIcon(model.providerId))).build()
        val title = model.shortTitle
        return when (type) {
            ComplicationType.RANGED_VALUE ->
                RangedValueComplicationData.Builder(model.percent.toFloat(), 0f, 100f, description)
                    .setText(PlainComplicationText.Builder(model.percentText).build())
                    .setTitle(PlainComplicationText.Builder(title).build())
                    // The provider's mark says whose limit it is; stale data shows "old" instead.
                    .apply { if (!model.stale) setMonochromaticImage(icon) }
                    .setTapAction(tap())
                    .build()
            ComplicationType.SHORT_TEXT ->
                // Omit the icon for stale data so faces that prefer it can show the old title.
                ShortTextComplicationData.Builder(PlainComplicationText.Builder(model.percentText).build(), description)
                    .apply { if (!model.stale) setMonochromaticImage(icon) }
                    .setTitle(PlainComplicationText.Builder(title).build())
                    .setTapAction(tap())
                    .build()
            ComplicationType.LONG_TEXT -> {
                val text = if (resetPrefix != null && resetAt != null)
                    // Counts down by itself between phone syncs.
                    TimeDifferenceComplicationText.Builder(TimeDifferenceStyle.SHORT_DUAL_UNIT, CountDownTimeReference(resetAt))
                        .setText("$resetPrefix^1")
                        .setMinimumTimeUnit(TimeUnit.MINUTES)
                        .build()
                else PlainComplicationText.Builder(longText).build()
                LongTextComplicationData.Builder(text, description)
                    .apply { model.account?.let { setTitle(PlainComplicationText.Builder(it.short(20)).build()) } }
                    .setMonochromaticImage(icon)
                    .setTapAction(tap())
                    .build()
            }
            else -> null
        }
    }

    /** No phone data yet: dashes, and a hint on the long form. */
    private fun noData(type: ComplicationType): ComplicationData? {
        val description = PlainComplicationText.Builder("Meterkat: no data from the phone").build()
        val dashes = PlainComplicationText.Builder("--").build()
        return when (type) {
            ComplicationType.RANGED_VALUE ->
                RangedValueComplicationData.Builder(0f, 0f, 100f, description)
                    .setText(dashes).setTitle(PlainComplicationText.Builder("sync").build()).setTapAction(tap()).build()
            ComplicationType.SHORT_TEXT ->
                ShortTextComplicationData.Builder(dashes, description)
                    .setTitle(PlainComplicationText.Builder("sync").build()).setTapAction(tap()).build()
            ComplicationType.LONG_TEXT ->
                LongTextComplicationData.Builder(PlainComplicationText.Builder("Open Meterkat on phone").build(), description)
                    .setTapAction(tap()).build()
            else -> null
        }
    }
}
