package com.sahil.meterkat.domain

import com.sahil.meterkat.model.*
import java.time.Instant
import kotlin.math.pow
import kotlin.math.sin

/**
 * The sample data behind "Try with sample data". Everything is made up, bundled in code and built
 * from one anchor time, so reset times are always in the future and the charts have history up to
 * the anchor. Nothing here touches the network, storage or a real client.
 */
object DemoData {
    const val CLIENT_ID = "demo"
    const val CLIENT_NAME = "Sample data"

    /** Sample data older than this is rebuilt, before its earliest reset (3 h 10 min) passes. */
    const val LIFETIME_SECONDS = 2 * 3_600L

    private const val FIVE_HOURS = 18_000L
    private const val WEEK = 7 * 86_400L
    private const val MONTH = 30 * 86_400L

    /** The sample client: one computer reporting four providers, with history. */
    fun client(now: Instant): ClientRecord =
        ClientRecord(
            id = CLIENT_ID,
            name = CLIENT_NAME,
            routes = emptyList(),
            snapshot =
                UsageSnapshot(
                    generatedAt = now.toString(),
                    host = CLIENT_NAME,
                    providers = listOf(claude(now), codex(now), copilot(now), openRouter()),
                ),
            history =
                UsageHistory(
                    generatedAt = now.toString(),
                    series =
                        listOf(
                            series("claude", "five_hour", now, FIVE_HOURS, 11_400, 32.0, 1.0),
                            series("claude", "weekly", now, WEEK, 2 * 86_400L + 13 * 3_600L, 75.0, 1.3),
                            series("claude", "weekly_fable", now, WEEK, 2 * 86_400L + 13 * 3_600L, 4.0, 1.6),
                            series("openai", "five_hour", now, FIVE_HOURS, 14_400, 18.0, 1.0),
                            series("openai", "weekly", now, WEEK, 4 * 86_400L, 28.0, 1.0),
                            series("copilot", "monthly", now, MONTH, 12 * 86_400L, 47.0, 1.0),
                        ),
                ),
            role = null,
        )

    /** The state the app shows in demo mode, built the way it merges real clients. */
    fun state(now: Instant, preferences: UsagePreferences): MeterkatState =
        ClientMerge.merge(listOf(client(now)), preferences)

    private fun window(
        id: String,
        kind: String,
        label: String,
        percent: Double,
        now: Instant,
        resetIn: Long,
        length: Long,
    ) = UsageWindow(id, kind, label, percent, now.plusSeconds(resetIn).toString(), length)

    private fun claude(now: Instant) =
        ProviderUsage(
            id = "claude",
            name = "Claude",
            plan = "max",
            account = "sample@example.com",
            status = "ok",
            fetchedAt = now.toString(),
            windows =
                listOf(
                    window("five_hour", "session", "5-hour", 32.0, now, 11_400, FIVE_HOURS),
                    window("weekly", "weekly", "Weekly", 75.0, now, 2 * 86_400L + 13 * 3_600L, WEEK),
                    window("weekly_fable", "model", "Fable", 4.0, now, 2 * 86_400L + 13 * 3_600L, WEEK),
                ),
            details = listOf(ProviderDetail("Extra usage", "Off")),
            breakdown =
                UsageBreakdown(
                    title = "Weekly usage by product",
                    window = "weekly",
                    asOf = now.toString(),
                    rows =
                        listOf(
                            BreakdownRow("claude_code", "Claude Code", 58.0),
                            BreakdownRow("chat", "Claude chat", 12.0),
                            BreakdownRow("cowork", "Cowork", 5.0),
                        ),
                ),
            apiCost =
                ApiCost(
                    weekUSD = 412.80,
                    monthUSD = 1_386.45,
                    weekTokens = 318_400_000,
                    monthTokens = 1_052_000_000,
                    priced = 3_870,
                    unpriced = 0,
                    periods =
                        mapOf(
                            "day" to
                                cost(61.35, 47_900_000, 41_000, 612_000, 44_100_000, 3_150_000, 540, "claude-sonnet-5-5" to 31_000_000L, "claude-opus-5-5" to 16_900_000L),
                            "week" to
                                cost(412.80, 318_400_000, 288_000, 3_900_000, 296_000_000, 18_200_000, 3_870, "claude-sonnet-5-5" to 204_000_000L, "claude-opus-5-5" to 98_000_000L, "claude-haiku-5-5" to 16_400_000L),
                            "month" to
                                cost(1_386.45, 1_052_000_000, 910_000, 12_700_000, 980_000_000, 58_400_000, 12_940, "claude-sonnet-5-5" to 690_000_000L, "claude-opus-5-5" to 310_000_000L, "claude-haiku-5-5" to 52_000_000L),
                            "all" to
                                cost(4_920.10, 3_640_000_000, 3_100_000, 41_000_000, 3_390_000_000, 205_000_000, 44_800, "claude-sonnet-5-5" to 2_400_000_000L, "claude-opus-5-5" to 1_100_000_000L, "claude-haiku-5-5" to 140_000_000L),
                        ),
                ),
        )

    private fun codex(now: Instant) =
        ProviderUsage(
            id = "openai",
            name = "ChatGPT",
            plan = "pro",
            account = "sample@example.com",
            status = "ok",
            fetchedAt = now.toString(),
            windows =
                listOf(
                    window("five_hour", "session", "5-hour", 18.0, now, 14_400, FIVE_HOURS),
                    window("weekly", "weekly", "Weekly", 28.0, now, 4 * 86_400L, WEEK),
                ),
            apiCost =
                ApiCost(
                    weekUSD = 96.20,
                    monthUSD = 340.75,
                    weekTokens = 84_000_000,
                    monthTokens = 291_000_000,
                    priced = 1_120,
                    unpriced = 12,
                    periods =
                        mapOf(
                            "week" to cost(96.20, 84_000_000, 61_000, 1_400_000, 80_000_000, 2_539_000, 1_120, "gpt-6.1-terra" to 59_000_000L, "gpt-6.1-sol" to 25_000_000L, unpriced = 12),
                            "month" to cost(340.75, 291_000_000, 214_000, 5_100_000, 277_000_000, 8_686_000, 3_980, "gpt-6.1-terra" to 205_000_000L, "gpt-6.1-sol" to 86_000_000L, unpriced = 40),
                        ),
                ),
        )

    private fun copilot(now: Instant) =
        ProviderUsage(
            id = "copilot",
            name = "Copilot",
            plan = "pro+",
            account = "sample-user",
            status = "ok",
            fetchedAt = now.toString(),
            windows = listOf(window("monthly", "monthly", "Monthly", 47.0, now, 12 * 86_400L, MONTH)),
            details = listOf(ProviderDetail("Premium requests", "705 of 1,500")),
        )

    /** The not-signed-in state, as a companion with no OpenRouter key reports it. */
    private fun openRouter() =
        ProviderUsage(
            id = "openrouter",
            name = "OpenRouter",
            status = "not_signed_in",
            error = "No OpenRouter key on this machine. Run meterkat config set-key openrouter.",
        )

    private fun cost(
        usd: Double,
        tokens: Long,
        input: Long,
        output: Long,
        cacheRead: Long,
        cacheWrite: Long,
        priced: Int,
        vararg models: Pair<String, Long>,
        unpriced: Int = 0,
    ) =
        CostPeriod(
            usd = usd,
            tokens = tokens,
            input = input,
            output = output,
            cacheRead = cacheRead,
            cacheWrite = cacheWrite,
            priced = priced,
            unpriced = unpriced,
            models = models.map { (name, count) -> ModelTokens(name, count, usd * count / tokens) },
        )

    /**
     * A usage curve for one window, from its start to [now]: a steady climb with a slight wobble
     * that never goes backwards, ending at [current] percent. [curve] above 1 means usage has sped
     * up over the window, which is what makes a long window project to run out early.
     */
    private fun series(
        provider: String,
        window: String,
        now: Instant,
        length: Long,
        resetIn: Long,
        current: Double,
        curve: Double,
    ): UsageSeries {
        val reset = now.plusSeconds(resetIn)
        val start = reset.minusSeconds(length)
        val elapsed = (now.epochSecond - start.epochSecond).coerceAtLeast(1)
        val step = if (length <= FIVE_HOURS) 300L else 3_600L
        val count = (elapsed / step).toInt()
        var previous = 0.0
        val points = ArrayList<List<Double>>(count + 2)
        for (i in 0..count) {
            val at = if (i == count) now.epochSecond else start.epochSecond + i * step
            val fraction = ((at - start.epochSecond).toDouble() / elapsed).coerceIn(0.0, 1.0)
            val wobble = 1.0 + 0.04 * sin(i * 0.9) * (1.0 - fraction)
            val raw = current * fraction.pow(curve) * wobble
            previous = if (i == count) current else maxOf(previous, minOf(raw, current))
            points += listOf(at.toDouble(), Math.round(previous * 10) / 10.0)
        }
        // The companion sends its own projection; use the curve's slope at the end of the window.
        val rate = curve * current / (elapsed / 3_600.0)
        val remaining = resetIn / 3_600.0
        val out = if (rate > 0 && current < 100 && (100 - current) / rate < remaining)
            now.plusSeconds(((100 - current) / rate * 3_600).toLong()).toString()
        else null
        return UsageSeries(
            provider = provider,
            window = window,
            resetsAt = reset.toString(),
            windowSeconds = length,
            points = points,
            prediction =
                UsagePredictionData(
                    current = current,
                    ratePerHour = rate,
                    projectedAtReset = current + rate * remaining,
                    runsOutAt = out,
                    basis = "recent_trend",
                    trendMinutes = length / 60.0 * 0.05,
                ),
        )
    }
}
