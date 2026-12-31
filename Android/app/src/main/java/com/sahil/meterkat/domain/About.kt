package com.sahil.meterkat.domain

/** One row of the About screen. The order and text are fixed by `docs/design-system.md`. */
sealed interface AboutEntry {
    /** The app icon and "Meterkat" in the title style. */
    data class Header(val name: String) : AboutEntry
    data class Line(val text: String) : AboutEntry
    data class Link(val text: String, val url: String, val detail: String? = null) : AboutEntry
    data class Licence(val name: String, val url: String)
    data class Licences(val title: String, val items: List<Licence>) : AboutEntry
}

object About {
    const val WEBSITE = "https://sahilsaleem.com"
    const val PRIVACY = "https://sahilsaleem.com/apps/meterkat/privacy"
    const val FEEDBACK = "mailto:support@sahilsaleem.com?subject=Meterkat%20feedback"
    const val SOURCE = "https://github.com/SahilUX/meterkat"
    const val TIP = "https://pay.ziina.com/sahil"
    const val ARCHIVO_LICENCE = "https://github.com/google/fonts/blob/main/ofl/archivo/OFL.txt"
    const val METERKAT_LICENCE = "https://github.com/SahilUX/meterkat/blob/main/LICENSE"
    const val FOOTNOTE =
        "Meterkat on your computer sends each provider sign-in only to its own provider. The other apps only read usage numbers from it."

    /** The rows above the closing paragraph. The tip row ("Support my work" on the phone) is for Android, Mac and Wear builds only. */
    fun entries(versionName: String, build: Int, includeTip: Boolean = true): List<AboutEntry> =
        buildList {
            add(AboutEntry.Header("Meterkat"))
            add(AboutEntry.Line("Version $versionName ($build)"))
            add(AboutEntry.Line("Tracks your AI plan usage."))
            add(AboutEntry.Link("Made by Sahil Saleem", WEBSITE))
            add(AboutEntry.Link("Privacy policy ↗", PRIVACY))
            add(AboutEntry.Link("Send feedback", FEEDBACK, "support@sahilsaleem.com"))
            add(
                AboutEntry.Licences(
                    "Open-source licences",
                    listOf(
                        AboutEntry.Licence("Archivo (SIL Open Font License 1.1)", ARCHIVO_LICENCE),
                        AboutEntry.Licence("Meterkat (AGPL-3.0)", METERKAT_LICENCE),
                    ),
                )
            )
            add(AboutEntry.Link("GitHub ↗", SOURCE))
            if (includeTip) add(AboutEntry.Link("Support my work ↗", TIP))
        }
}
