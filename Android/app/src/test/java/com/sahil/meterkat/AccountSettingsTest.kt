package com.sahil.meterkat

import com.sahil.meterkat.domain.AlertSummary
import com.sahil.meterkat.domain.ProviderList
import com.sahil.meterkat.domain.accountNumber
import com.sahil.meterkat.domain.shortAccount
import com.sahil.meterkat.domain.spokenName
import com.sahil.meterkat.model.ProviderPreferences
import com.sahil.meterkat.model.ProviderUsage
import com.sahil.meterkat.model.UsagePreferences
import com.sahil.meterkat.model.UsageWindow
import com.sahil.meterkat.model.usageJson
import com.sahil.meterkat.ui.pageDepth
import com.sahil.meterkat.ui.pageTitle
import com.sahil.meterkat.ui.previousPage
import com.sahil.meterkat.widget.WIDGET_ACCOUNT_GONE
import com.sahil.meterkat.widget.widgetMissing
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Hiding, ordering and alerts per account: the cases of `AccountSettingsTests` in the Apple apps. */
class AccountSettingsTest {
    private fun usage(id: String, account: String?, percent: Double = 10.0, status: String = "ok") =
        ProviderUsage(id, id.replaceFirstChar(Char::uppercase), plan = "max", account = account, status = status,
            windows = listOf(UsageWindow("five_hour", "session", "5-hour", percent, "2027-01-01T00:00:00Z")))

    private val one = usage("claude", "one@example.com")
    private val two = usage("claude", "two@example.com", 80.0)
    private val three = usage("claude", "three@example.com", 40.0)
    private val all = listOf(one, usage("openai", "other@example.com"), two, three)

    private fun accounts(prefs: UsagePreferences, reported: List<ProviderUsage> = all) =
        ProviderList.displayed(reported, prefs).map { it.account }

    @Test
    fun settingsSavedBeforeAccountsKeepTheirMeaning() {
        val prefs = usageJson.decodeFromString<UsagePreferences>("""{"providers":{"claude":{"limitThreshold":90.0,"resetWindows":["weekly"]}}}""")
        assertTrue(ProviderList.isShown(two, prefs))
        assertEquals(prefs.providers["claude"], ProviderList.alerts(two, prefs))
        assertEquals(listOf("one@example.com", "two@example.com", "three@example.com", "other@example.com"), accounts(prefs))
        // A provider that is off leaves with all its accounts.
        assertEquals(listOf("other@example.com"), accounts(ProviderList.set("claude", false, prefs)))
    }

    @Test
    fun ownAlertsStayWithTheAccountAndCanBeDropped() {
        var prefs = UsagePreferences(providers = mapOf("claude" to ProviderPreferences(limitThreshold = 90.0)))
        prefs = ProviderList.setAlerts(ProviderPreferences(limitThreshold = 60.0), two, prefs)
        prefs = prefs.copy(providers = mapOf("claude" to ProviderPreferences(limitThreshold = 70.0)))
        assertEquals(70.0, ProviderList.alerts(one, prefs).limitThreshold, 0.0)
        assertEquals(60.0, ProviderList.alerts(two, prefs).limitThreshold, 0.0)
        assertEquals("Max plan · own alerts", AlertSummary.account(two, prefs))
        assertEquals(prefs, usageJson.decodeFromString<UsagePreferences>(usageJson.encodeToString(prefs)))
        prefs = ProviderList.setAlerts(null, two, prefs)
        assertEquals(70.0, ProviderList.alerts(two, prefs).limitThreshold, 0.0)
        assertTrue(prefs.accounts.isEmpty())
    }

    @Test
    fun aHiddenAccountLeavesNoNumberOrName() {
        var prefs = ProviderList.setShown(false, one, UsagePreferences())
        val shown = ProviderList.displayed(all, prefs)
        assertEquals(listOf("two@example.com", "three@example.com", "other@example.com"), shown.map { it.account })
        assertEquals(listOf(1, 2, null), shown.map { it.accountNumber })
        assertEquals(listOf("two", "three", null), shown.map { it.shortAccount(14) })
        assertEquals("Claude, account 1, two@example.com", shown[0].spokenName())
        assertEquals(listOf("one@example.com"), ProviderList.hidden(all, prefs).map { it.account })
        assertEquals("3 accounts · 1 hidden", AlertSummary.accounts("claude", prefs, all))
        assertNull(AlertSummary.accounts("openai", prefs, all))
        prefs = ProviderList.setShown(false, two, prefs)
        assertEquals(listOf<Int?>(null, null), ProviderList.displayed(all, prefs).map { it.accountNumber })
    }

    /** The setting can't be changed any more once the account is the only one, so it mustn't blank the provider. */
    @Test
    fun aHiddenAccountShowsWhenItIsTheOnlyOneLeft() {
        val prefs = ProviderList.setShown(false, one, UsagePreferences())
        assertEquals(listOf("one@example.com"), accounts(prefs, listOf(one)))
        assertTrue(ProviderList.hidden(listOf(one), prefs).isEmpty())
    }

    @Test
    fun reorderKeepsAccountsThatAreAwayAndNewOnesLast() {
        val prefs = ProviderList.reorderAccounts(listOf(three, one, two).map { it.identityKey }, UsagePreferences())
        assertEquals(listOf("three@example.com", "one@example.com", "two@example.com"), accounts(prefs, listOf(one, two, three)))
        assertEquals(listOf("three@example.com", "one@example.com", "new@example.com"),
            accounts(prefs, listOf(usage("claude", "new@example.com"), one, three)))
        val swapped = ProviderList.reorderAccounts(listOf(one, three).map { it.identityKey }, prefs)
        assertEquals(listOf(two, one, three).map { it.identityKey }, swapped.accountOrder)
    }

    @Test
    fun aSignedOutEntryDoesNotCountAsAnAccount() {
        val out = usage("claude", null, status = "not_signed_in")
        assertEquals(listOf<String?>("one@example.com"), accounts(UsagePreferences(), listOf(out, one)))
        assertEquals(listOf<String?>(null), accounts(UsagePreferences(), listOf(out)))
    }

    @Test
    fun aWidgetsMissingAccountIsNamed() {
        val gone = widgetMissing("openai|gone@example.com")!!
        assertEquals("ChatGPT, account 1, gone@example.com", gone.spokenName())
        assertNull(widgetMissing("openai|unknown@computer")!!.accountNumber)
        assertNull(widgetMissing("newprovider|work"))
        assertEquals("Account not found", WIDGET_ACCOUNT_GONE)
    }

    @Test
    fun theAccountPageGoesBackToItsProvider() {
        val page = "account:claude|one@example.com"
        assertEquals("provider:claude", previousPage(page))
        assertEquals(pageDepth("provider:claude") + 1, pageDepth(page))
        assertEquals("Account", pageTitle(page))
    }
}
