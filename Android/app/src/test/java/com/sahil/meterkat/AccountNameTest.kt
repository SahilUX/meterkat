package com.sahil.meterkat

import com.sahil.meterkat.domain.AccountName
import org.junit.Assert.assertEquals
import org.junit.Test

/** The naming cases are the same as in `AccountNameTests` of the Apple apps. */
class AccountNameTest {
    private fun short(limit: Int, vararg names: String?) = names.indices.map { AccountName.short(names.toList(), it, limit) }

    @Test
    fun shortNames() {
        assertEquals(listOf("sam", "second.account"), short(14, "sam@example.com", "second.account@example.com"))
        assertEquals(listOf("sam", "second"), short(11, "sam@example.com", "second.account@example.com"))
        // One name at two domains.
        assertEquals(listOf("example.com", "studio.org"), short(14, "sam@example.com", "sam@studio.org"))
        assertEquals(listOf("Default", "work", "Account 3"), short(11, "default", "work", null))
        assertEquals(listOf("codex", "codex_2"), short(11, "~/.codex", "~/.codex_2"))
        assertEquals(listOf("gemini-work", "octocat"), short(11, "C:\\Users\\sam\\.gemini-work", "octocat"))
        assertEquals(listOf("work", "Mini"), short(11, "work", "work (Mini)"))
        // Cut at the end, never in the middle, and never into another account's name.
        assertEquals(listOf("averyveryv…", "b"), short(11, "averyveryverylongname@example.com", "b@example.com"))
        assertEquals(listOf("Account 1", "Account 2"), short(11, "alexanderthegreat@a.com", "alexanderthegrand@a.com"))
        assertEquals(listOf("Account 1", "Account 2"), short(8, "team.design@a.com", "team.develop@a.com"))
    }

    @Test
    fun fullNames() {
        val names = listOf("default", null, "sam@example.com", " ")
        assertEquals(listOf("Default", "Account 2", "sam@example.com", "Account 4"), names.indices.map { AccountName.full(names, it) })
        assertEquals("a.\u200Bb\u200B@c.\u200Bd", AccountName.wrapping("a.b@c.d"))
    }
}
