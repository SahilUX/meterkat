import SwiftUI

/// Everything for one provider account on the Usage tab: every window it
/// reports as a graph at equal priority, with the legend once, then the
/// button to its API costs and tokens.
struct ProviderPage: View {
    @EnvironmentObject private var store: UsageStore
    let provider: ProviderUsage
    let now: Date
    let mode: BarMode
    let freshness: ProviderFreshness
    let onSelectWindow: (UsageWindow) -> Void
    let onCosts: () -> Void

    /// Set while `FoldColumns` lays the page out beside the iPhone Duo's fold: the
    /// parts then come out one by one, marked where the second column may start.
    var splitsAtFold = false

    var body: some View {
        if splitsAtFold {
            parts
        } else {
            VStack(alignment: .leading, spacing: 24) {
                parts
            }
        }
    }

    @ViewBuilder
    private var parts: some View {
        if provider.sourceIsStale == true {
            Label("Last saved from \(provider.sourceClientName ?? "client")", systemImage: "clock.arrow.circlepath")
                .brandFont(.meta)
                .foregroundStyle(Brand.ink)
        }
        if provider.isOK {
            if provider.stale == true {
                StaleNote(provider: provider)
                    .brandFont(.meta)
                    .foregroundStyle(Brand.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if provider.windows.isEmpty {
                Text("No limits reported.")
                    .brandFont(.body)
                    .foregroundStyle(Brand.inkSecondary)
            } else {
                UsageGraphLegend()
                if splitsAtFold {
                    // The first graph stays under the legend; any later one may start the second column.
                    ForEach(provider.windows) { window in
                        let first = window.id == provider.windows.first?.id
                        graph(window)
                            .foldColumnSpacing(first ? nil : Self.graphSpacing)
                            .foldColumnBreak(!first)
                    }
                } else {
                    VStack(alignment: .leading, spacing: Self.graphSpacing) {
                        ForEach(provider.windows) { window in
                            graph(window)
                        }
                    }
                }
            }
            if let details = provider.details, !details.isEmpty {
                detailsList(details)
                    .foldColumnBreak()
            }
        } else {
            ProviderProblem(provider: provider)
        }
        if hasCosts {
            Button(action: onCosts) {
                HStack(spacing: 6) {
                    Text("API costs and tokens")
                    Image(systemName: "chevron.right").imageScale(.small)
                }
            }
            .buttonStyle(PlainActionStyle())
            .accessibilityHint("Estimated cost at API rates, and token counts")
            .foldColumnBreak()
        }
    }

    private static let graphSpacing: CGFloat = 32

    private func graph(_ window: UsageWindow) -> some View {
        WindowGraph(provider: provider, window: window, mode: mode, now: now,
                    freshness: freshness) { onSelectWindow(window) }
    }

    private var hasCosts: Bool {
        // The same test as the sheet's product list, so the button never opens an empty sheet.
        provider.apiCost != nil || provider.breakdown?.rows.contains { $0.percent.rounded() > 0 } == true
    }

    /// The provider's extra facts ("Extra usage: Off · $0.00 of $50.00"):
    /// the label over its value, so neither is squeezed at large text sizes.
    private func detailsList(_ details: [ProviderDetail]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(details) { detail in
                VStack(alignment: .leading, spacing: 2) {
                    Text(detail.label)
                        .brandFont(.meta)
                        .foregroundStyle(Brand.inkSecondary)
                    Text(detail.value)
                        .brandFont(.body)
                        .foregroundStyle(Brand.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

// MARK: - Graph

/// One window's graph with its header. A tap opens the window's detail;
/// VoiceOver reads it as one button with the spoken summary.
struct WindowGraph: View {
    @EnvironmentObject private var store: UsageStore
    let provider: ProviderUsage
    let window: UsageWindow
    let mode: BarMode
    let now: Date
    let freshness: ProviderFreshness
    let onOpen: () -> Void

    var body: some View {
        let series = store.history?.series(provider: provider.identityKey, window: window.id)
        Button(action: onOpen) {
            UsageChartView(
                window: window,
                providerID: provider.id,
                mode: mode,
                samples: series?.samples ?? [],
                now: now,
                predictionData: series?.prediction,
                isCompact: true,
                compactChartHeight: 132,
                showsHeader: true,
                providerName: provider.name,
                updatedAt: freshness.updatedAt,
                isCached: freshness.isCached,
                freshness: freshness.graphNote,
                inspectable: false
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(GraphButtonStyle())
        .accessibilityHint("Opens the details")
    }
}

// MARK: - Problem

/// Why a provider has no numbers: signed out, no plan, or an error. Words and
/// an icon in ink, never colour alone, and never a zero in place of a reading.
struct ProviderProblem: View {
    let provider: ProviderUsage

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .brandFont(.body)
                .foregroundStyle(Brand.ink)
                .accessibilityHidden(true)
            Text(verbatim: message)
                .brandFont(.body)
                .foregroundStyle(Brand.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch provider.status {
        case "not_signed_in": return "person.crop.circle.badge.xmark"
        case "no_plan": return "minus.circle"
        default: return "exclamationmark.triangle"
        }
    }

    /// The companion's words, with Markdown code ticks dropped: a code span
    /// would set the command in a larger monospaced face mid-sentence.
    private var message: String {
        rawMessage.replacingOccurrences(of: "`", with: "")
    }

    private var rawMessage: String {
        switch provider.status {
        case "not_signed_in": return provider.error ?? "Not signed in on the companion machine."
        case "no_plan": return provider.error ?? "This account has no plan with usage limits."
        default: return provider.error ?? "Couldn't fetch usage."
        }
    }
}
