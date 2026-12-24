import SwiftUI

/// One provider account's API costs and tokens: what its CLI use would cost
/// at standard API rates, token counts and the split by product. The range
/// switch lives only here. The figures are estimates, not a bill, and the
/// sheet says so.
struct APICostSheet: View {
    @EnvironmentObject private var model: CompanionModel
    let providerKey: String
    let onDone: () -> Void
    @AppStorage("dashboardCostRange") private var range: APICostRange = .week

    var body: some View {
        VStack(spacing: 0) {
            RailScrollView {
                content
                    // Room for the rail.
                    .padding(.leading, 32)
                    .padding([.trailing, .top], 24)
                    .padding(.bottom, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            // The sheet's one primary action, bottom-trailing as on the Mac.
            HStack {
                Spacer()
                Button("Done", action: onDone)
                    .keyButtonStyle(InkButtonStyle(), ring: 26)
                    .keyboardShortcut(.defaultAction)
            }
                .padding(24)
                .background {
                    Button("Close", action: onDone)
                        .keyboardShortcut(.cancelAction)
                        .opacity(0)
                        .focusable(false)
                        .accessibilityHidden(true)
                }
        }
        .background(Brand.ground)
    }

    @ViewBuilder
    private var content: some View {
        if let provider = model.provider(key: providerKey) {
            VStack(alignment: .leading, spacing: 32) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        ProviderLogo(providerID: provider.id)
                            .frame(width: 14, height: 14)
                            .accessibilityHidden(true)
                        Text(provider.name).brandFont(.label).foregroundStyle(Brand.ink)
                    }
                    Text("API costs and tokens")
                        .brandFont(.title)
                        .foregroundStyle(Brand.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("Estimates at standard API rates, worked out from CLI logs. They aren't what you were billed.")
                        .brandFont(.body)
                        .foregroundStyle(Brand.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if provider.apiCost != nil {
                        note("Costs and tokens cover this Mac only. For the total across all your computers, open Meterkat on your phone with each computer paired.")
                    }
                }
                if let cost = provider.apiCost {
                    BrandSegmented(label: "Range", options: APICostRange.allCases.map { ($0, Self.label($0)) },
                                   selection: $range)
                    if let period = cost.period(range) {
                        costSection(cost, period)
                        tokenSection(cost, period)
                        if provider.id == ProviderID.openai.rawValue {
                            note("On Plus, Pro and Business, some ChatGPT use counts toward the same limits as Codex. These estimates count only Codex on this Mac, so your limits can move more than they show.")
                        }
                    } else {
                        Label("Update the companion on this Mac to 2.2 or later to see the \(range.longLabel).",
                              systemImage: "arrow.down.circle")
                            .brandFont(.body)
                            .foregroundStyle(Brand.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let breakdown = provider.breakdown {
                    productSection(breakdown, provider: provider)
                }
            }
        } else {
            Text("This provider isn't reported any more.")
                .brandFont(.body)
                .foregroundStyle(Brand.inkSecondary)
        }
    }

    static func label(_ range: APICostRange) -> String {
        switch range {
        case .day: return "24h"
        case .week: return "7 days"
        case .month: return "30 days"
        case .all: return "All time"
        }
    }

    // MARK: Cost

    private func costSection(_ cost: APICost, _ period: APICostPeriod) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            heading("Cost at API rates")
            VStack(alignment: .leading, spacing: 2) {
                Text(period.priced > 0 || period.usd > 0 ? UsageFormat.usd(period.usd) : "—")
                    .brandFont(.number)
                    .foregroundStyle(Brand.ink)
                Text("Estimated · \(rangeText(cost))")
                    .brandFont(.meta)
                    .foregroundStyle(Brand.inkSecondary)
            }
            .accessibilityElement(children: .combine)
            let priced = (period.models ?? []).filter { ($0.usd ?? 0) > 0 }.sorted { ($0.usd ?? 0) > ($1.usd ?? 0) }
            if !priced.isEmpty {
                rows(priced.prefix(5).map { ($0.model, UsageFormat.usd($0.usd ?? 0)) })
            }
            note(costCaption(cost, period))
        }
    }

    private func costCaption(_ cost: APICost, _ period: APICostPeriod) -> String {
        let machines = cost.machines ?? 1
        let source = machines > 1 ? "CLI tokens from \(machines) computers" : "Local CLI tokens"
        var text = "\(source), priced at standard API rates (October 2026)."
        if period.unpriced > 0 {
            text += " \(period.unpriced.formatted()) requests use models without listed prices."
        }
        if let note = estimatedNote(cost) { text += " " + note }
        return text
    }

    // MARK: Tokens

    private func tokenSection(_ cost: APICost, _ period: APICostPeriod) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            heading("Tokens")
            if let tokens = period.tokens {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(UsageFormat.tokens(tokens)).brandFont(.number)
                        Text("tokens").brandFont(.body).foregroundStyle(Brand.inkSecondary)
                    }
                    .foregroundStyle(Brand.ink)
                    Text(rangeText(cost))
                        .brandFont(.meta)
                        .foregroundStyle(Brand.inkSecondary)
                }
                .accessibilityElement(children: .combine)
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 24, verticalSpacing: 12) {
                    if let kinds = kinds(period) {
                        GridRow {
                            ForEach(kinds, id: \.label) { kind in
                                stat(kind.label, UsageFormat.tokens(kind.value),
                                     detail: tokens > 0 ? UsageFormat.percent(Double(kind.value) / Double(tokens) * 100) : nil)
                            }
                        }
                    }
                    if period.requests > 0 {
                        GridRow {
                            stat("Requests", period.requests.formatted())
                            stat("Per request", UsageFormat.tokens(tokens / period.requests))
                        }
                    }
                }
                if let models = period.models, !models.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("By model").brandFont(.label).foregroundStyle(Brand.ink)
                        rows(models.prefix(5).map { ($0.model, UsageFormat.tokens($0.tokens)) })
                    }
                }
                note(tokenCaption(cost))
            } else {
                note("This companion doesn't report token counts for the \(range.longLabel).")
            }
        }
    }

    private func tokenCaption(_ cost: APICost) -> String {
        let machines = cost.machines ?? 1
        var text = machines > 1 ? "Summed across \(machines) computers." : "From this account's local CLI logs."
        if let note = estimatedNote(cost) {
            text += " " + note + " Requests count only days with logs."
        }
        return text
    }

    private func kinds(_ period: APICostPeriod) -> [(label: String, value: Int)]? {
        guard let input = period.input, let output = period.output,
              let read = period.cacheRead, let write = period.cacheWrite else { return nil }
        return [("Input", input), ("Output", output), ("Cache read", read), ("Cache write", write)]
    }

    // MARK: Products

    @ViewBuilder
    private func productSection(_ breakdown: UsageBreakdown, provider: ProviderUsage) -> some View {
        let shares = breakdown.rows.filter { $0.percent.rounded() > 0 }.sorted { $0.percent > $1.percent }
        if !shares.isEmpty {
            let window = breakdown.window.flatMap { id in provider.windows.first { $0.id == id } }
            let windowName = window.map { UsageGraphText.spokenWindowName($0.displayTitle(providerID: provider.id)) }
            VStack(alignment: .leading, spacing: 16) {
                heading("Usage by product")
                rows(shares.map { ($0.label, UsageFormat.percent($0.percent)) })
                note("How the \(windowName ?? "plan")'s usage so far splits across products. The shares add up to what you've used, not to your limit."
                     + (breakdown.asOf.map { " As of \($0.formatted(date: .omitted, time: .shortened))." } ?? ""))
            }
        }
    }

    // MARK: Pieces

    private func heading(_ text: String) -> some View {
        Text(text)
            .brandFont(.section)
            .foregroundStyle(Brand.ink)
            .accessibilityAddTraits(.isHeader)
            .railSection(text)
    }

    private func rows(_ items: [(label: String, value: String)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(items, id: \.label) { item in
                HStack(alignment: .firstTextBaseline) {
                    Text(item.label)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 16)
                    Text(item.value)
                        .monospacedDigit()
                }
                .brandFont(.body)
                .foregroundStyle(Brand.ink)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: 400, alignment: .leading)
    }

    private func stat(_ label: String, _ value: String, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .brandFont(.meta)
                .foregroundStyle(Brand.inkSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .brandFont(.label)
                    .monospacedDigit()
                    .foregroundStyle(Brand.ink)
                if let detail {
                    Text(detail)
                        .brandFont(.meta)
                        .foregroundStyle(Brand.inkSecondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .brandFont(.meta)
            .foregroundStyle(Brand.inkSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// "Last 7 days", or "Since 15 Jul 2026" for all time.
    private func rangeText(_ cost: APICost) -> String {
        if range == .all, let since = cost.since {
            return "Since \(since.formatted(date: .abbreviated, time: .omitted))"
        }
        return range.longLabel.prefix(1).uppercased() + range.longLabel.dropFirst()
    }

    private func estimatedNote(_ cost: APICost) -> String? {
        guard range == .all, let through = cost.estimatedThrough else { return nil }
        return "Through \(through.formatted(date: .abbreviated, time: .omitted)), from Claude Code's /stats history, with the token-type split estimated."
    }
}
