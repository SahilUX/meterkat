import AppIntents
import WidgetKit

/// Provider picker for the configurable widgets.
enum ProviderChoice: String, AppEnum {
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
    static var caseDisplayRepresentations: [ProviderChoice: DisplayRepresentation] = [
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

    var providerID: ProviderID {
        switch self {
        case .claude: return .claude
        case .openai: return .openai
        case .opencode: return .opencode
        case .openrouter: return .openrouter
        case .copilot: return .copilot
        case .gemini: return .gemini
        case .cursor: return .cursor
        case .zai: return .zai
        case .kimi: return .kimi
        case .minimax: return .minimax
        case .bailian: return .bailian
        case .deepseek: return .deepseek
        case .tokenharbor: return .tokenharbor
        case .antigravity: return .antigravity
        }
    }
}

struct WidgetProviderOptions: DynamicOptionsProvider {
    static func choices(for providers: [ProviderID]) -> [ProviderChoice] {
        let choices = providers.compactMap { ProviderChoice(rawValue: $0.rawValue) }
        return choices.isEmpty ? [.claude] : choices
    }

    static var currentChoices: [ProviderChoice] {
        choices(for: SharedStore.usageSettings.addedProviders(in: SharedStore.lastSnapshot))
    }

    func results() async throws -> [ProviderChoice] {
        Self.currentChoices
    }

    func defaultResult() async -> ProviderChoice? {
        Self.currentChoices.first
    }
}

/// The accounts of the widget's provider when it has several, by the name the app shows.
struct UsageLimitAccountOptions: DynamicOptionsProvider {
    @IntentParameterDependency<UsageLimitIntent>(\.$provider) var intent

    func results() async throws -> [String] {
        SharedStore.displayedSnapshot?.accountChoices(of: intent?.provider.providerID) ?? []
    }
}

struct ProviderLimitsAccountOptions: DynamicOptionsProvider {
    @IntentParameterDependency<ProviderLimitsIntent>(\.$provider) var intent

    func results() async throws -> [String] {
        SharedStore.displayedSnapshot?.accountChoices(of: intent?.provider.providerID) ?? []
    }
}

/// Limit picker for the configurable "Usage Limit" widget.
enum WindowChoice: String, AppEnum {
    case fiveHour
    case weekly
    case fable
    case monthly
    case daily

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Limit"
    static var caseDisplayRepresentations: [WindowChoice: DisplayRepresentation] = [
        .fiveHour: "5-hour",
        .weekly: "Weekly",
        .fable: "Fable weekly",
        .monthly: "Monthly",
        .daily: "Daily"
    ]

    var slot: WindowSlot {
        switch self {
        case .fiveHour: return .fiveHour
        case .weekly: return .weekly
        case .fable: return .fable
        case .monthly: return .monthly
        case .daily: return .daily
        }
    }
}

struct UsageLimitIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Usage Limit"
    static var description = IntentDescription("Choose which provider and usage limit to show.")

    @Parameter(title: "Provider", optionsProvider: WidgetProviderOptions())
    var provider: ProviderChoice?

    /// Nil: the provider's primary account.
    @Parameter(title: "Account", description: "For a provider with several accounts.",
               optionsProvider: UsageLimitAccountOptions())
    var account: String?

    var selectedProvider: ProviderID {
        (provider ?? WidgetProviderOptions.currentChoices.first ?? .claude).providerID
    }

    @Parameter(title: "Limit", default: .fiveHour)
    var window: WindowChoice

    /// The chosen limit, or the provider's first one if it has no such limit
    /// (OpenRouter and Gemini have only a daily one, Copilot only a monthly one),
    /// so switching providers doesn't leave the widget on a limit it can't have.
    var slot: WindowSlot {
        let slots = selectedProvider.widgetSlots
        return slots.contains(window.slot) ? window.slot : slots.first ?? window.slot
    }
}

struct ProviderLimitsIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Provider Limits"
    static var description = IntentDescription("Choose which provider's limits to show.")

    @Parameter(title: "Provider", optionsProvider: WidgetProviderOptions())
    var provider: ProviderChoice?

    /// Nil: the provider's primary account.
    @Parameter(title: "Account", description: "For a provider with several accounts.",
               optionsProvider: ProviderLimitsAccountOptions())
    var account: String?

    var selectedProvider: ProviderID {
        (provider ?? WidgetProviderOptions.currentChoices.first ?? .claude).providerID
    }
}
