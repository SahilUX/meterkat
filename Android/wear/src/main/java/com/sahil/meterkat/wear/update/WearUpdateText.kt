package com.sahil.meterkat.wear.update

import com.sahil.meterkat.domain.NoteBlock
import com.sahil.meterkat.domain.ReleaseNotes
import com.sahil.meterkat.update.UpdatePhase

/** Where the README says how to install the watch app from a phone or computer. */
const val WEAR_README_URL = "https://github.com/SahilUX/meterkat#wear-os"

/** What the watch's update screen shows for an [UpdatePhase]. */
sealed interface WearUpdateView {
    /** The Update and Later chips. */
    data object Offer : WearUpdateView

    /** A spinner or ring; [fraction] is null while the size is unknown. [cancellable] while downloading. */
    data class Progress(val label: String, val fraction: Float?, val cancellable: Boolean) : WearUpdateView

    /** A failure worth retrying here, such as a dropped connection. */
    data class Error(val message: String) : WearUpdateView

    /** The watch won't install from Meterkat: install the APK from the phone instead. */
    data object InstallFromPhone : WearUpdateView
}

object WearUpdateText {
    fun view(phase: UpdatePhase): WearUpdateView =
        when (phase) {
            UpdatePhase.Idle -> WearUpdateView.Offer
            is UpdatePhase.Downloading ->
                WearUpdateView.Progress(
                    "Downloading" + (phase.fraction?.let { " ${(it * 100).toInt()}%" } ?: "…"),
                    phase.fraction,
                    cancellable = true,
                )
            UpdatePhase.Verifying -> WearUpdateView.Progress("Checking the download…", null, cancellable = false)
            UpdatePhase.Installing -> WearUpdateView.Progress("Installing…", null, cancellable = false)
            is UpdatePhase.Failed ->
                if (phase.refused) WearUpdateView.InstallFromPhone else WearUpdateView.Error(phase.message)
        }

    /**
     * Release notes short enough for a watch: headings dropped, bullets and paragraphs on their
     * own lines, cut at a word near [maxChars] with an ellipsis. Empty when there are none.
     */
    fun notes(body: String, maxChars: Int = 220): String {
        val lines =
            ReleaseNotes.parse(body).mapNotNull {
                when (it) {
                    is NoteBlock.Heading -> null
                    is NoteBlock.Bullet -> "• ${it.text}"
                    is NoteBlock.Paragraph -> it.text
                }
            }
        val text = lines.joinToString("\n")
        if (text.length <= maxChars) return text
        val cut = text.take(maxChars)
        val space = cut.lastIndexOfAny(charArrayOf(' ', '\n'))
        return (if (space > maxChars / 2) cut.take(space) else cut).trimEnd(' ', '\n', ',', '.', ';', ':') + "…"
    }
}
