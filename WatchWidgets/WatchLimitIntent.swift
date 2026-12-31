import AppIntents
import WidgetKit

/// Provider picker for the complication. "Most used" follows whichever provider
/// has the highest percentage, so the default needs no setup.
enum WatchProviderChoice: String, AppEnum {
    case mostUsed
    case claude
    case openai
    case opencode
    case openrouter
    case copilot
    case gemini
    case cursor
    case zai
    case kimi
    case minimax
    case bailian
    case deepseek
    case tokenharbor
    case antigravity

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Provider"
    static var caseDisplayRepresentations: [WatchProviderChoice: DisplayRepresentation] = [
        .mostUsed: "Most used",
        .claude: "Claude",
        .openai: "ChatGPT",
        .opencode: "OpenCode",
        .openrouter: "OpenRouter",
        .copilot: "Copilot",
        .gemini: "Gemini",
        .cursor: "Cursor",
        .zai: "Z.ai",
        .kimi: "Moonshot Kimi",
        .minimax: "MiniMax",
        .bailian: "Alibaba Coding Plan",
        .deepseek: "DeepSeek API",
        .tokenharbor: "Token Harbor",
        .antigravity: "Antigravity"
    ]

    /// Nil for "Most used".
    var providerID: ProviderID? {
        ProviderID(rawValue: rawValue)
    }
}

struct WatchProviderOptions: DynamicOptionsProvider {
    static func choices(for providerIDs: [String]?) -> [WatchProviderChoice] {
        [.mostUsed] + (providerIDs ?? []).compactMap { id in
            guard let provider = ProviderID(rawValue: id) else { return nil }
            return WatchProviderChoice(rawValue: provider.rawValue)
        }
    }

    func results() async throws -> [WatchProviderChoice] {
        Self.choices(for: WatchUsageStore().widgetProviderIDs)
    }
}

/// Limit picker for the complication.
enum WatchWindowChoice: String, AppEnum {
    case mostUsed
    case fiveHour
    case weekly
    case fable
    case monthly
    case daily

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Limit"
    static var caseDisplayRepresentations: [WatchWindowChoice: DisplayRepresentation] = [
        .mostUsed: "Most used",
        .fiveHour: "5-hour",
        .weekly: "Weekly",
        .fable: "Fable weekly",
        .monthly: "Monthly",
        .daily: "Daily"
    ]

    /// Nil for "Most used".
    var slot: WindowSlot? {
        switch self {
        case .mostUsed: return nil
        case .fiveHour: return .fiveHour
        case .weekly: return .weekly
        case .fable: return .fable
        case .monthly: return .monthly
        case .daily: return .daily
        }
    }
}

/// The accounts of the complication's provider when it has several.
struct WatchAccountOptions: DynamicOptionsProvider {
    @IntentParameterDependency<WatchLimitIntent>(\.$provider) var intent

    func results() async throws -> [String] {
        WatchUsageStore().load()?.snapshot.accountChoices(of: intent?.provider.providerID) ?? []
    }
}

struct WatchLimitIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Usage Limit"
    static var description = IntentDescription("Choose which provider and usage limit to show. The default is the limit you have used most.")

    @Parameter(title: "Provider", default: .mostUsed, optionsProvider: WatchProviderOptions())
    var provider: WatchProviderChoice

    /// Nil: the most used of the provider's accounts.
    @Parameter(title: "Account", description: "For a provider with several accounts.",
               optionsProvider: WatchAccountOptions())
    var account: String?

    @Parameter(title: "Limit", default: .mostUsed)
    var window: WatchWindowChoice

    var choice: WatchLimitChoice {
        WatchLimitChoice(provider: provider.providerID, slot: window.slot, account: account)
    }
}
