package com.sahil.meterkat.domain

/** One row of the About screen. The order and text are fixed by `docs/design-system.md`. */
sealed interface AboutEntry {
    /** The app icon and "Meterkat" in the title style. */
    data class Header(val name: String) : AboutEntry
    data class Line(val text: String) : AboutEntry
    data class Link(val text: String, val url: String) : AboutEntry
    data class Licences(val title: String, val items: List<String>) : AboutEntry
}

object About {
    const val WEBSITE = "https://sahilsaleem.com"
    const val PRIVACY = "https://sahilsaleem.com/apps/meterkat/privacy"
    const val FEEDBACK = "mailto:support@sahilsaleem.com?subject=Meterkat%20feedback"
    const val SOURCE = "https://github.com/SahilUX/meterkat"
    const val TIP = "https://pay.ziina.com/sahil"
    const val FOOTNOTE =
        "Your provider sign-ins stay on the computer running the companion. Meterkat's apps only read usage numbers from it."

    /** The rows above the closing paragraph. The tip row ("Support my work" on the phone) is for Android, Mac and Wear builds only. */
    fun entries(versionName: String, build: Int, includeTip: Boolean = true): List<AboutEntry> =
        buildList {
            add(AboutEntry.Header("Meterkat"))
            add(AboutEntry.Line("Version $versionName (build $build)"))
            add(AboutEntry.Line("Tracks your AI plan usage."))
            add(AboutEntry.Link("Made by Sahil Saleem", WEBSITE))
            add(AboutEntry.Link("Privacy policy", PRIVACY))
            add(AboutEntry.Link("Send feedback", FEEDBACK))
            add(
                AboutEntry.Licences(
                    "Open-source licences",
                    listOf("Archivo (OFL 1.1)", "Meterkat (AGPL-3.0)"),
                )
            )
            add(AboutEntry.Link("Source code on GitHub ↗", SOURCE))
            if (includeTip) add(AboutEntry.Link("Support my work ↗", TIP))
        }
}
