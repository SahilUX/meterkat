package com.sahil.meterkat.domain

/**
 * How an account's name reads where there isn't room for all of it. Kept the same as `AccountName` in
 * Shared: both run the same cases in their tests.
 */
object AccountName {
    /** The name of the account at [index] of a provider's visible accounts, in full. */
    fun full(names: List<String?>, index: Int): String {
        val name = clean(names[index]) ?: return numbered(index)
        return if (name.lowercase() == "default") "Default" else name
    }

    /**
     * The same in at most [limit] characters and unlike any other account's: "second.account" for
     * "second.account@example.com", "codex_2" for "~/.codex_2", and "Account 2" when no part of it does.
     */
    fun short(names: List<String?>, index: Int, limit: Int): String {
        if (clean(names[index]) == null) return numbered(index)
        val own = reduced(names, index)
        val others = names.indices.filter { it != index }.map { reduced(names, it).lowercase() }
        fun isOnlyOne(text: String): Boolean =
            text.lowercase().let { lower -> others.none { it == lower || cut(it, limit).lowercase() == lower } }
        if (own.length <= limit) return if (isOnlyOne(own) || others.none { it == own.lowercase() }) own else numbered(index)
        var kept = own
        while (true) {
            val end = kept.indexOfLast { it in "._-+ " }
            if (end < 3) break
            kept = kept.take(end)
            if (kept.length <= limit && others.none { it.startsWith(kept.lowercase()) }) return kept
        }
        val shortened = cut(own, limit)
        return if (isOnlyOne(shortened)) shortened else numbered(index)
    }

    /** The full name with the places it may break onto a second line: before "@" and after ". _ -". */
    fun wrapping(name: String): String =
        buildString {
            for (character in name) {
                if (character == '@') append('\u200B')
                append(character)
                if (character in "._-") append('\u200B')
            }
        }

    private fun numbered(index: Int) = "Account ${index + 1}"

    private fun clean(name: String?): String? = name?.trim()?.takeIf { it.isNotEmpty() }

    private fun cut(text: String, limit: Int): String =
        if (text.length <= limit) text else text.take(limit - 1).trim { it in "._-+ " } + "…"

    /**
     * The part that tells an account apart: an email's name (its domain when two share the name), a
     * folder's own name, or what stands in brackets after a shared name.
     */
    private fun reduced(names: List<String?>, index: Int): String {
        val all = names.indices.map { part(full(names, it)) }
        val own = all[index]
        if (all.count { it.lowercase() == own.lowercase() } < 2) return own
        val name = full(names, index)
        val at = name.lastIndexOf('@')
        return if (at in 0 until name.length - 1 && !name.endsWith(")")) name.substring(at + 1) else name
    }

    private fun part(name: String): String {
        val open = name.lastIndexOf(" (")
        if (name.endsWith(")") && open >= 0) {
            val label = name.substring(open + 2).dropLast(1)
            if (label.isNotEmpty()) return part(label)
        }
        if (name.startsWith("~") || name.startsWith("/") || ":\\" in name) {
            val last = name.split('/', '\\').lastOrNull { it.isNotEmpty() } ?: name
            return last.trimStart('.').ifEmpty { last }
        }
        val at = name.indexOf('@')
        return if (at > 0) name.take(at) else name
    }
}
