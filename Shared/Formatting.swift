import SwiftUI

/// Readings and dates come from another device, and `Int(_:)` traps on NaN, infinity
/// and anything out of its range. These hold a number to a safe range first (NaN
/// reads as 0). The limits are far past any real value, so only a bad one is cut off.
enum SafeNumber {
    /// Ten years of 365 days.
    static let maxSeconds: Double = 10 * 365 * 86_400

    /// A whole number never goes past this either side of zero. It is far below
    /// `Int.max` and a `Double` holds it exactly.
    static let maxWhole: Double = 1e15

    /// A time interval as whole seconds, within ±`maxSeconds`.
    static func seconds(_ interval: TimeInterval) -> Int {
        Int(limited(interval))
    }

    /// A time interval kept to ±`maxSeconds` and still fractional, for code that
    /// compares or divides it before it makes a whole number.
    static func limited(_ interval: TimeInterval) -> TimeInterval {
        clamp(interval, to: maxSeconds)
    }

    /// `Int(value)` for any `Double`: cut off at ±`maxWhole`, NaN reads as 0.
    /// A value in range converts exactly as `Int(value)` does.
    static func int(_ value: Double) -> Int {
        Int(clamp(value, to: maxWhole))
    }

    /// A percentage within the limit the Watch payload uses, either side of zero.
    static func percent(_ value: Double) -> Double {
        clamp(value, to: WatchWindow.maxShownPercent)
    }

    private static func clamp(_ value: Double, to limit: Double) -> Double {
        value.isNaN ? 0 : min(max(value, -limit), limit)
    }
}

enum UsageFormat {
    static func percent(_ value: Double) -> String {
        "\(Int(SafeNumber.percent(value).rounded()))%"
    }

    /// "Resets in 2h 14m", "Resets in 3d 4h", "Reset" or "No reset time".
    static func resetText(_ window: UsageWindow, now: Date = .now) -> String {
        guard let resetsAt = window.resetsAt else { return "No reset time" }
        if resetsAt <= now { return "Reset" }
        return "Resets in " + countdown(to: resetsAt, from: now)
    }

    /// "Resets in 4 hr 43 min (Sat, 3:09 AM)" — the long form used on the
    /// dashboard and in notifications.
    static func resetTextDetailed(_ window: UsageWindow, now: Date = .now) -> String {
        guard let resetsAt = window.resetsAt else { return "No reset time" }
        if resetsAt <= now { return "Reset" }
        let day = resetsAt.formatted(.dateTime.weekday(.abbreviated))
        let time = resetsAt.formatted(date: .omitted, time: .shortened)
        return "Resets in \(longCountdown(to: resetsAt, from: now)) (\(day), \(time))"
    }

    /// "4 hr 43 min", "5 days 22 hr", "12 min".
    static func longCountdown(to date: Date, from now: Date = .now) -> String {
        let seconds = max(0, SafeNumber.seconds(date.timeIntervalSince(now)))
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3_600
        let minutes = (seconds % 3_600) / 60
        if days > 0 { return "\(days) \(days == 1 ? "day" : "days") \(hours) hr" }
        if hours > 0 { return "\(hours) hr \(minutes) min" }
        return "\(max(minutes, 1)) min"
    }

    static func countdown(to date: Date, from now: Date = .now) -> String {
        let seconds = max(0, SafeNumber.seconds(date.timeIntervalSince(now)))
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3_600
        let minutes = (seconds % 3_600) / 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(minutes)m" }
        return "\(max(minutes, 1))m"
    }

    /// "$12.34", or "<$0.01" for a cost too small to round to a cent.
    static func usd(_ value: Double) -> String {
        value > 0 && value < 0.01 ? "<$0.01" : value.formatted(.currency(code: "USD"))
    }

    /// "1.24B", "512K", "38".
    static func tokens(_ count: Int) -> String {
        count.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)))
    }

    static func tint(for percent: Double) -> Color {
        switch percent {
        case ..<60: return .green
        case ..<85: return .orange
        default: return .red
        }
    }

    /// RGB entries are explicit for both grounds; only logos and the opt-in menu bar use these.
    static let providerLogoPalette: [ProviderID: (light: UInt32, dark: UInt32)] = [
        // https://github.com/anthropics/skills/blob/main/skills/brand-guidelines/SKILL.md
        // Claude Crail orange.
        .claude: (0xD97757, 0xD97757),
        // https://openai.com/brand/
        // Monochrome Blossom; Meterkat ink.
        .openai: (0x111111, 0xFFFFFF),
        // https://opencode.ai/brand
        // Monochrome mark; Meterkat ink.
        .opencode: (0x111111, 0xFFFFFF),
        // https://openrouter.ai/brand/
        // Official Grape on light and Volt on dark.
        .openrouter: (0x7624F4, 0xC8FF00),
        // https://brand.github.com/brand-identity/copilot
        // Monochrome mark; Meterkat ink.
        .copilot: (0x111111, 0xFFFFFF),
        // https://blog.google/company-news/inside-google/company-announcements/gradient-g-logo-design/
        // Google blue; gradient to Google red EA4335.
        .gemini: (0x4285F4, 0x4285F4),
        // https://cursor.com/brand
        // Monochrome cube; Meterkat ink.
        .cursor: (0x111111, 0xFFFFFF),
        // https://chat.z.ai/
        // Monochrome Z lettermark; Meterkat ink.
        .zai: (0x111111, 0xFFFFFF),
        // https://www.kimi.com/resources/kimi-brand
        // Brand blue from the colour system.
        .kimi: (0x007CFF, 0x007CFF),
        // https://www.minimax.io/
        // Pink F52C6B from the official pink/orange logo.
        .minimax: (0xF52C6B, 0xF52C6B),
        // https://www.alibabacloud.com/en/brand
        // Alibaba Cloud orange FF6A00, darkened on white for 3:1 contrast.
        .bailian: (0xC95300, 0xFF6A00),
        // https://www.deepseek.com/
        // DeepSeek blue.
        .deepseek: (0x4D6BFE, 0x4D6BFE),
        // https://tokenharbor.ai/
        // Official mark uses currentColor; Meterkat ink.
        .tokenharbor: (0x111111, 0xFFFFFF),
        // https://antigravity.google/press/
        // Primary blue from the full-colour icon; compact single-colour fallback.
        .antigravity: (0x3186FF, 0x3186FF),
    ]

    /// True for marks drawn in ink (near-black on light, white on dark), such as OpenAI's, and
    /// for providers without a palette entry. A menu bar draws these in its own label colour.
    static func isMonochromeLogo(_ id: String) -> Bool {
        guard let entry = ProviderID(rawValue: id.lowercased()).flatMap({ providerLogoPalette[$0] }) else { return true }
        return entry.light == 0x111111 && entry.dark == 0xFFFFFF
    }

    static func providerLogoColor(_ id: String, scheme: ColorScheme) -> Color {
        let entry = ProviderID(rawValue: id.lowercased()).flatMap { providerLogoPalette[$0] }
        let rgb = scheme == .dark ? (entry?.dark ?? 0xFFFFFF) : (entry?.light ?? 0x111111)
        return Color(.sRGB, red: Double((rgb >> 16) & 255) / 255,
                     green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255, opacity: 1)
    }

    /// A small two-stop approximation of Google's current multicolour spark.
    static func providerLogoStyle(_ id: String, scheme: ColorScheme) -> AnyShapeStyle {
        if id.lowercased() == "gemini" {
            return AnyShapeStyle(LinearGradient(colors: [providerLogoColor(id, scheme: scheme),
                Color(.sRGB, red: 234 / 255, green: 67 / 255, blue: 53 / 255, opacity: 1)],
                startPoint: .bottomTrailing, endPoint: .topLeading))
        }
        return AnyShapeStyle(providerLogoColor(id, scheme: scheme))
    }

    static func providerTint(_ id: String, scheme: ColorScheme = .light) -> Color {
        providerLogoColor(id, scheme: scheme)
    }
}

enum Freshness {
    /// "just now", "4 min ago", "3 hr ago", "2 days ago".
    static func age(since date: Date, now: Date) -> String {
        let seconds = max(0, SafeNumber.limited(now.timeIntervalSince(date)))
        if seconds < 60 { return "just now" }
        if seconds < 3_600 { return "\(SafeNumber.int(seconds / 60)) min ago" }
        if seconds < 2 * 86_400 { return "\(SafeNumber.int(seconds / 3_600)) hr ago" }
        return "\(SafeNumber.int(seconds / 86_400)) days ago"
    }
}
