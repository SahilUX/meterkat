package com.sahil.meterkat.domain

/** The words of the update screens, the same plain flow as the Mac app. Pure, so it is unit tested. */
object UpdateCopy {
    const val TITLE = "A new version of Meterkat is ready"
    const val ACTION = "Update"
    const val RETRY = "Try again"

    /**
     * The "What's new" lines of a release: its bullets and paragraphs without headings (GitHub's
     * own "What's Changed") and without the changelog link line, at most [limit] of them.
     */
    fun whatsNew(blocks: List<NoteBlock>, limit: Int = 6): List<String> =
        blocks
            .filter { it !is NoteBlock.Heading }
            .map { it.text.trim() }
            .filter { it.isNotEmpty() && !it.startsWith("Full Changelog", ignoreCase = true) }
            .take(limit)

    /** "What's new: …" when the release has one line of notes (as the Mac shows it), else null. */
    fun summary(lines: List<String>): String? = lines.singleOrNull()?.let { "What's new: $it" }

    /** The line under the title: "Version 2.8.0 · 12 MB". Version numbers stay out of headings. */
    fun detail(version: String, size: String?): String =
        listOfNotNull("Version $version", size).joinToString(" · ")
}
