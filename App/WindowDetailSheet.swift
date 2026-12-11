import SwiftUI

/// One window in full: the number at detail size, the graph with its axes and
/// outlook, then the reset, pace against even pace, the forecast and its basis
/// and freshness. No money or token figures. A pinned Done closes it. Opened
/// from a graph or the next-limit notice; closing returns to the same page.
struct WindowDetailSheet: View {
    @EnvironmentObject private var store: UsageStore
    @Environment(\.dismiss) private var dismiss
    let detail: WindowDetail

    private var provider: ProviderUsage? {
        store.visibleProviders.first { $0.identityKey == detail.providerKey }
    }

    private var mode: BarMode { store.settings.barMode }

    var body: some View {
        ScrollView {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                Group {
                    if let provider, let window = provider.windows.first(where: { $0.id == detail.windowID }) {
                        content(provider: provider, window: window, now: context.date)
                    } else {
                        Text("This limit isn't reported any more.")
                            .brandFont(.body)
                            .foregroundStyle(Brand.inkSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 24)
                .padding(.bottom, 16)
            }
        }
        .background(Brand.ground)
        .pinnedPrimaryAction("Done") { dismiss() }
        .presentationDetents([.medium, .large])
        .brandSheet()
        .brandContext(.phone)
    }

    private func content(provider: ProviderUsage, window: UsageWindow, now: Date) -> some View {
        let series = store.history?.series(provider: provider.identityKey, window: window.id)
        let freshness = store.freshness(for: provider, now: now)
        let projection = UsageProjection.resolve(window: window, samples: series?.samples ?? [],
                                                 data: series?.prediction, now: now)
        let title = window.displayTitle(providerID: provider.id)
        let used = window.isReset(at: now) ? 0 : max(window.percent, 0)
        return VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ProviderLogo(providerID: provider.id)
                        .frame(width: 16, height: 16)
                        .accessibilityHidden(true)
                    Text(provider.name)
                        .brandFont(.label)
                        .foregroundStyle(Brand.ink)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        heading(title)
                        Spacer(minLength: 8)
                        number(used)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        heading(title)
                        number(used)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                UsageChartView(
                    window: window,
                    providerID: provider.id,
                    mode: mode,
                    samples: series?.samples ?? [],
                    now: now,
                    predictionData: series?.prediction,
                    isCompact: true,
                    compactChartHeight: 200,
                    providerName: provider.name,
                    updatedAt: freshness.updatedAt,
                    isCached: freshness.isCached,
                    showsOutlook: false
                )
                UsageGraphLegend()
            }

            VStack(alignment: .leading, spacing: 20) {
                fact("Resets", resetText(window, now: now))
                let pace = paceText(window, now: now)
                fact("Pace", pace.headline, detail: pace.detail)
                let outlook = forecast(projection, window: window)
                fact("Forecast", outlook.headline, detail: outlook.detail)
                fact("Updated", updatedText(freshness), detail: provider.isStale ? provider.error : nil)
            }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .brandFont(.title)
            .foregroundStyle(Brand.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func number(_ used: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(UsageFormat.percent(mode.value(used: used)))
                .brandFont(.number, prominent: true)
                .foregroundStyle(Brand.ink)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(mode == .used ? "used" : "left")
                .brandFont(.body)
                .foregroundStyle(Brand.inkSecondary)
                .fixedSize()
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    /// A label over its value, so the text has the full width at every size.
    private func fact(_ label: String, _ value: String, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .brandFont(.meta)
                .foregroundStyle(Brand.inkSecondary)
            Text(value)
                .brandFont(.body)
                .foregroundStyle(Brand.ink)
            if let detail {
                Text(detail)
                    .brandFont(.meta)
                    .foregroundStyle(Brand.inkSecondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// "4 min ago" or "Cached · 12 min ago": the row already says "Updated".
    private func updatedText(_ freshness: ProviderFreshness) -> String {
        if store.isDemo { return "Sample data, made up for this tour" }
        guard let text = freshness.text else { return "Not yet" }
        guard text.hasPrefix("Updated ") else { return text }
        let rest = text.dropFirst("Updated ".count)
        return rest.prefix(1).uppercased() + rest.dropFirst()
    }

    private func resetText(_ window: UsageWindow, now: Date) -> String {
        guard let resetsAt = window.resetsAt else { return "No reset time reported" }
        guard resetsAt > now else { return "This window has reset" }
        let line = UsageGraphText.resetLine(resetsAt: resetsAt, now: now) ?? ""
        return line.hasPrefix("Resets ") ? String(line.dropFirst("Resets ".count)) : line
    }

    /// "12 points under even pace" and "Even pace by now: 45% used".
    private func paceText(_ window: UsageWindow, now: Date) -> (headline: String, detail: String?) {
        guard let delta = window.paceDelta(at: now), let elapsed = window.elapsedFraction(at: now) else {
            return ("Not known for this window", nil)
        }
        let even = mode.value(used: elapsed * 100)
        let detail = "Even pace by now: \(UsageFormat.percent(even)) \(mode == .used ? "used" : "left")"
        let points = SafeNumber.int(abs(delta).rounded())
        if delta > PaceHint.tolerance { return ("\(points) points ahead of even pace", detail) }
        if delta < -PaceHint.tolerance { return ("\(points) points under even pace", detail) }
        return ("On even pace", detail)
    }

    private func forecast(_ projection: UsageProjection?, window: UsageWindow) -> (headline: String, detail: String?) {
        guard let projection else { return ("Not enough history for a forecast yet", nil) }
        if projection.current >= 100 { return ("Limit reached until the reset", nil) }
        if let outlook = projection.detailOutlook(windowSeconds: window.windowSeconds) {
            return (outlook.headline, "\(outlook.detail) \(projection.basisDescription).")
        }
        return (projection.outlookText, "\(projection.basisDescription).")
    }
}
