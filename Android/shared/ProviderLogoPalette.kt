package com.sahil.meterkat.brand

/** Shared by phone, widgets and Wear; RGB pairs are light and dark respectively. */
val providerLogoPalette: Map<String, Pair<Int, Int>> = mapOf(
    // https://github.com/anthropics/skills/blob/main/skills/brand-guidelines/SKILL.md
    // Claude Crail orange.
    "claude" to (0xD97757 to 0xD97757),
    // https://openai.com/brand/
    // Monochrome Blossom; Meterkat ink.
    "openai" to (0x111111 to 0xFFFFFF),
    // https://opencode.ai/brand
    // Monochrome mark; Meterkat ink.
    "opencode" to (0x111111 to 0xFFFFFF),
    // https://openrouter.ai/brand/
    // Official Grape on light and Volt on dark.
    "openrouter" to (0x7624F4 to 0xC8FF00),
    // https://brand.github.com/brand-identity/copilot
    // Monochrome mark; Meterkat ink.
    "copilot" to (0x111111 to 0xFFFFFF),
    // https://blog.google/company-news/inside-google/company-announcements/gradient-g-logo-design/
    // Google blue; gradient to Google red EA4335.
    "gemini" to (0x4285F4 to 0x4285F4),
    // https://cursor.com/brand
    // Monochrome cube; Meterkat ink.
    "cursor" to (0x111111 to 0xFFFFFF),
    // https://chat.z.ai/
    // Monochrome Z lettermark; Meterkat ink.
    "zai" to (0x111111 to 0xFFFFFF),
    // https://www.kimi.com/resources/kimi-brand
    // Brand blue from the colour system.
    "kimi" to (0x007CFF to 0x007CFF),
    // https://www.minimax.io/
    // Pink F52C6B from the official pink/orange logo.
    "minimax" to (0xF52C6B to 0xF52C6B),
    // https://www.alibabacloud.com/en/brand
    // Alibaba Cloud orange FF6A00, darkened on white for 3:1 contrast.
    "bailian" to (0xC95300 to 0xFF6A00),
    // https://www.deepseek.com/
    // DeepSeek blue.
    "deepseek" to (0x4D6BFE to 0x4D6BFE),
    // https://tokenharbor.ai/
    // Official mark uses currentColor; Meterkat ink.
    "tokenharbor" to (0x111111 to 0xFFFFFF),
    // https://antigravity.google/press/
    // Primary blue from the full-colour icon; compact single-colour fallback.
    "antigravity" to (0x3186FF to 0x3186FF),
)

fun providerLogoArgb(id: String, dark: Boolean): Int {
    val entry = providerLogoPalette[id.lowercase()]
    return 0xFF000000.toInt() or (if (dark) entry?.second ?: 0xFFFFFF else entry?.first ?: 0x111111)
}
