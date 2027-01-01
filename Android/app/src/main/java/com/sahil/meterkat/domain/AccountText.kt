package com.sahil.meterkat.domain

import com.sahil.meterkat.model.ProviderUsage

/** Set when the provider has several visible accounts ([ProviderList.displayed]): 1, 2, … */
val ProviderUsage.accountNumber: Int?
    get() = accountPosition?.takeIf { accountPeers != null }?.plus(1)

/** The account's name in full, when there is another one to tell it from. */
val ProviderUsage.accountTitle: String?
    get() = accountPeers?.let { peers -> accountPosition?.takeIf { it in peers.indices }?.let { AccountName.full(peers, it) } }

fun ProviderUsage.shortAccount(limit: Int): String? =
    accountPeers?.let { peers -> accountPosition?.takeIf { it in peers.indices }?.let { AccountName.short(peers, it, limit) } }

/** "ChatGPT, account 2, second.account@example.com": what TalkBack reads for the entry. */
fun ProviderUsage.spokenName(provider: String = name): String {
    val title = accountTitle ?: return provider
    val number = "account $accountNumber"
    return if (title.lowercase() == number) "$provider, $number" else "$provider, $number, $title"
}
