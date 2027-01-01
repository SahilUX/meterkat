import SwiftUI

// The Watch app's screens as plain views: the usage comes in as a parameter
// and nothing here talks to WatchConnectivity, so SharedTests can draw them
// on a Mac for visual proofs. White text on the brand's #111111 ground,
// the watch column of the type table, no bars and no boxes.

// MARK: - Home

/// The home screen: the first provider's leading window as one big number,
/// every other provider as a compact row, then the status and About.
struct WatchHomeContent: View {
    let usage: WatchUsage?
    var now: Date = .now

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let usage {
                    loaded(usage)
                } else {
                    empty
                }
                WatchAboutRow()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
        }
        .watchGround()
        .navigationTitle("Meterkat")
    }

    @ViewBuilder
    private func loaded(_ usage: WatchUsage) -> some View {
        let isSample = usage.isSample == true
        let primary = usage.providers.first { !$0.windows.isEmpty }
        let others = usage.providers.filter { $0.key != primary?.key }
        WatchStatusRow(usage: usage, now: now)
        if let primary, let window = primary.windows.first {
            NavigationLink {
                WatchProviderDetail(provider: primary, isSample: isSample, now: now)
            } label: {
                WatchPrimaryBlock(provider: primary, shortAccount: usage.shortAccount(of: primary, limit: 20), window: window, now: now)
            }
            .buttonStyle(.plain)
        }
        if !others.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(others, id: \.key) { provider in
                    NavigationLink {
                        WatchProviderDetail(provider: provider, isSample: isSample, now: now)
                    } label: {
                        WatchProviderRow(provider: provider, shortAccount: usage.shortAccount(of: provider, limit: 20), now: now)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 8) {
            AmberGaugeTile(size: 40)
            Text(WatchText.openOnPhone)
                .brandFont(.section)
                .foregroundStyle(Brand.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(WatchText.emptyDetail)
                .brandFont(.meta)
                .foregroundStyle(Brand.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Sample data, or how long ago the iPhone last synced. Never colour alone.
struct WatchStatusRow: View {
    let usage: WatchUsage
    let now: Date

    var body: some View {
        let isSample = usage.isSample == true
        let isOld = now.timeIntervalSince(usage.updatedAt) >= WatchText.staleAfter
        HStack(spacing: 6) {
            if isSample || isOld {
                Image(systemName: isSample ? "testtube.2" : "clock")
                    .font(.system(size: 12))
                    .accessibilityHidden(true)
            }
            Text(WatchText.status(updatedAt: usage.updatedAt, isSample: isSample, now: now))
                .brandFont(isSample ? .label : .meta)
        }
        .foregroundStyle(isSample ? Brand.ink : Brand.inkSecondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

/// The leading value: provider and window named, the value in Archivo, its reset.
struct WatchPrimaryBlock: View {
    let provider: WatchProvider
    var shortAccount: String?
    let window: WatchWindow
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                ProviderLogo(providerID: provider.id)
                    .frame(width: 16, height: 16)
                    .accessibilityHidden(true)
                Text(provider.name)
                    .brandFont(.section)
                    .foregroundStyle(Brand.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Circle()
                    .fill(Brand.amber)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
            }
            WatchAccountLine(account: provider.account, short: shortAccount)
                .foregroundStyle(Brand.ink)
            Text(WatchText.windowName(window))
                .brandFont(.meta)
                .foregroundStyle(Brand.inkSecondary)
                .lineLimit(1)
            WatchValue(window: window, now: now)
            Text(WatchText.resetLine(window, now: now))
                .brandFont(.meta)
                .foregroundStyle(Brand.inkSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(WatchText.spokenSummary(provider: provider, window: window, now: now))
        .accessibilityHint("Shows every limit")
    }
}

/// "42%" in Archivo with a small "used" on the same baseline.
struct WatchValue: View {
    let window: WatchWindow
    let now: Date

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(WatchText.value(window, now: now))
                .brandFont(.number)
                .foregroundStyle(Brand.ink)
            Text("used")
                .brandFont(.meta)
                .foregroundStyle(Brand.inkSecondary)
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// Another provider: its name, its leading window's short name and value.
struct WatchProviderRow: View {
    let provider: WatchProvider
    var shortAccount: String?
    let now: Date

    private var shortName: String {
        let short = ProviderID(rawValue: provider.id)?.displayName ?? provider.name
        return short.count < provider.name.count ? short : provider.name
    }

    private func name(_ text: String) -> some View {
        Text(text)
            .brandFont(.label)
            .foregroundStyle(Brand.ink)
            .lineLimit(1)
    }

    var body: some View {
        let window = provider.windows.first
        VStack(alignment: .leading, spacing: 0) {
            row(window)
            WatchAccountLine(account: provider.account, short: shortAccount)
                .foregroundStyle(Brand.inkSecondary)
                // Under the name: the logo and the space after it.
                .padding(.leading, 20)
        }
        .frame(minHeight: 28)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(window.map { WatchText.spokenSummary(provider: provider, window: $0, now: now) }
                            ?? "\(provider.name), no limit data")
        .accessibilityHint("Shows every limit")
    }

    private func row(_ window: WatchWindow?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            ProviderLogo(providerID: provider.id)
                .frame(width: 14, height: 14)
                .accessibilityHidden(true)
            // "Copilot" rather than "GitHub Cop…" on the smaller watches.
            ViewThatFits(in: .horizontal) {
                name(provider.name)
                name(shortName)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 4)
            if let window {
                Text(WatchText.shortLabel(window))
                    .brandFont(.meta)
                    .foregroundStyle(Brand.inkSecondary)
                    .lineLimit(1)
                Text(WatchText.value(window, now: now))
                    .brandFont(.label)
                    .foregroundStyle(Brand.ink)
                    .lineLimit(1)
                    .fixedSize()
            } else {
                Text(provider.status == "ok" ? "No limit data" : provider.status.replacingOccurrences(of: "_", with: " "))
                    .brandFont(.meta)
                    .foregroundStyle(Brand.inkSecondary)
                    .lineLimit(1)
            }
        }
    }
}

/// Which account this is, when the provider has several.
struct WatchAccountLine: View {
    let account: String?
    let short: String?

    var body: some View {
        if let account {
            ViewThatFits(in: .horizontal) {
                Text(account)
                Text(short ?? account)
            }
            .brandFont(.meta)
            .lineLimit(1)
        }
    }
}

// MARK: - Provider detail

/// Every window of one provider with its value and reset. Opened over the list.
struct WatchProviderDetail: View {
    let provider: WatchProvider
    var isSample = false
    var now: Date = .now

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if isSample {
                    Label(WatchText.sampleData, systemImage: "testtube.2")
                        .brandFont(.label)
                        .foregroundStyle(Brand.ink)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.name)
                        .brandFont(.title)
                        .foregroundStyle(Brand.ink)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .accessibilityAddTraits(.isHeader)
                    if let account = provider.account {
                        Text(AccountName.wrapping(account))
                            .brandFont(.meta)
                            .foregroundStyle(Brand.inkSecondary)
                            .lineLimit(2)
                            .accessibilityLabel(account)
                    }
                }
                if provider.windows.isEmpty {
                    Text(provider.status == "ok" ? "No limit data" : provider.status.replacingOccurrences(of: "_", with: " "))
                        .brandFont(.body)
                        .foregroundStyle(Brand.inkSecondary)
                }
                ForEach(provider.windows) { window in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(WatchText.windowName(window))
                            .brandFont(.section)
                            .foregroundStyle(Brand.ink)
                            .lineLimit(2)
                        WatchValue(window: window, now: now)
                        Text(WatchText.resetLine(window, now: now))
                            .brandFont(.meta)
                            .foregroundStyle(Brand.inkSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(WatchText.spokenSummary(provider: provider, window: window, now: now))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
        }
        .watchGround()
    }
}

// MARK: - About

/// The row at the end of the home screen that opens About.
struct WatchAboutRow: View {
    var body: some View {
        NavigationLink {
            AboutView()
        } label: {
            HStack {
                Text("About Meterkat")
                    .brandFont(.label)
                    .foregroundStyle(Brand.ink)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Brand.inkSecondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Ground

extension View {
    /// The brand ground behind a Watch screen: #111111, drawn under the
    /// navigation chrome too.
    @ViewBuilder
    fileprivate func watchGround() -> some View {
        #if os(watchOS)
        containerBackground(Brand.ground, for: .navigation)
        #else
        background(Brand.ground)
        #endif
    }
}
