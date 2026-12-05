package com.sahil.meterkat.wear

import androidx.annotation.DrawableRes

/** The monochrome provider marks, the same artwork as the phone app. */
@DrawableRes
fun providerIcon(id: String): Int = when (id) {
    "claude" -> R.drawable.provider_claude
    "openai" -> R.drawable.provider_openai
    "opencode" -> R.drawable.provider_opencode
    "openrouter" -> R.drawable.provider_openrouter
    "copilot" -> R.drawable.provider_copilot
    "gemini" -> R.drawable.provider_gemini
    "cursor" -> R.drawable.provider_cursor
    "zai" -> R.drawable.provider_zai
    "kimi" -> R.drawable.provider_kimi
    "minimax" -> R.drawable.provider_minimax
    "bailian" -> R.drawable.provider_bailian
    "deepseek" -> R.drawable.provider_deepseek
    "tokenharbor" -> R.drawable.provider_tokenharbor
    "antigravity" -> R.drawable.provider_antigravity
    else -> R.drawable.provider_claude
}
