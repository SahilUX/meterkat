import SwiftUI
import UIKit

// The iPhone app's brand pieces: button styles, list and section styling, the
// drawn gauge mark and freshness wording. `docs/design-system.md` is the spec.

// MARK: - Buttons

/// The one primary action on a screen: an ink fill with ground-coloured text
/// on one line, full width. Pinned at the bottom with `pinnedPrimaryAction`.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brandFont(.label)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(Brand.ground)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Brand.ink.opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.3),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// A secondary action: plain ink label, no outline or fill, a 44 pt target.
struct PlainActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brandFont(.label)
            .foregroundStyle(Brand.ink)
            .frame(minHeight: 44, alignment: .leading)
            .opacity(isEnabled ? (configuration.isPressed ? 0.55 : 1) : 0.35)
            .contentShape(Rectangle())
    }
}

/// No chrome; dims a touch while pressed so the tap registers.
struct GraphButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

extension View {
    /// Pins a screen's one primary action to the bottom, full width, on the
    /// ground, with an optional plain secondary action under it. On the iPhone
    /// Duo it keeps a phone-sized column and stays off a half-open fold.
    func pinnedPrimaryAction<Secondary: View>(
        _ title: LocalizedStringKey,
        isEnabled: Bool = true,
        action: @escaping () -> Void,
        @ViewBuilder secondary: () -> Secondary
    ) -> some View {
        let secondaryView = secondary()
        return safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 4) {
                Button(action: action) { Text(title) }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!isEnabled)
                secondaryView
                    .frame(maxWidth: .infinity)
            }
            .fittingBesideFold(maxWidth: DuoColumn.width - 2 * DuoColumn.padding)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 8)
            .background(Brand.ground)
        }
    }

    func pinnedPrimaryAction(_ title: LocalizedStringKey, isEnabled: Bool = true,
                             action: @escaping () -> Void) -> some View {
        pinnedPrimaryAction(title, isEnabled: isEnabled, action: action) { EmptyView() }
    }

    /// A native list or form on the brand ground: no grouped grey, ink tint,
    /// Archivo for the text the app owns.
    func brandList() -> some View {
        listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Brand.ground)
            .brandFont(.body)
            .foregroundStyle(Brand.ink)
            .tint(Brand.ink)
    }

    /// Rows sit on the ground, not on a grouped box.
    func brandRows() -> some View {
        listRowBackground(Brand.ground)
    }
}

/// A normal-case `section` header and a `meta` footer for a native list
/// section. No uppercase, no eyebrow.
struct BrandSection<Content: View, Footer: View>: View {
    let title: String?
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    init(_ title: String? = nil, @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.title = title
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        Section {
            content
        } header: {
            if let title {
                Text(title)
                    .brandFont(.section)
                    .foregroundStyle(Brand.ink)
                    .textCase(nil)
                    .accessibilityAddTraits(.isHeader)
            }
        } footer: {
            footer
                .brandFont(.meta)
                .foregroundStyle(Brand.inkSecondary)
        }
        .brandRows()
    }
}

extension BrandSection where Footer == EmptyView {
    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, content: content, footer: { EmptyView() })
    }
}

extension BrandSection where Footer == Text {
    init(_ title: String? = nil, footer: String, @ViewBuilder content: () -> Content) {
        // Backticks would set a command in a larger monospaced face mid-sentence.
        self.init(title, content: content, footer: { Text(verbatim: footer.replacingOccurrences(of: "`", with: "")) })
    }
}

/// Secondary text: `meta` in `inkSecondary`.
struct MetaText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .brandFont(.meta)
            .foregroundStyle(Brand.inkSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Freshness

enum Freshness {
    /// "just now", "4 min ago", "3 hr ago", "2 days ago".
    static func age(since date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "just now" }
        if seconds < 3_600 { return "\(Int(seconds / 60)) min ago" }
        if seconds < 2 * 86_400 { return "\(Int(seconds / 3_600)) hr ago" }
        return "\(Int(seconds / 86_400)) days ago"
    }
}

/// How fresh one provider's numbers are.
struct ProviderFreshness {
    /// "Updated 2 min ago" or "Cached · 12 min ago"; nil in the sample.
    var text: String?
    /// The numbers are a saved copy, not a live reading.
    var isCached: Bool
    /// When the numbers were read, for spoken summaries.
    var updatedAt: Date?

    /// Only cached numbers add a note to each graph's reset line.
    var graphNote: String? { isCached ? text : nil }
}

extension UsageStore {
    /// The companion can't be reached, but the last snapshot is still on screen.
    var isShowingCachedData: Bool {
        snapshot != nil && lastError != nil && !isDemo
    }

    func freshness(for provider: ProviderUsage, now: Date) -> ProviderFreshness {
        // The sample is made up each time it's drawn: there is no age to show.
        if isDemo { return ProviderFreshness(text: nil, isCached: false, updatedAt: nil) }
        let date = provider.fetchedAt ?? snapshot?.generatedAt
        if isShowingCachedData || provider.isStale {
            return ProviderFreshness(text: date.map { "Cached · \(Freshness.age(since: $0, now: now))" } ?? "Cached",
                                     isCached: true, updatedAt: date)
        }
        return ProviderFreshness(text: date.map { "Updated \(Freshness.age(since: $0, now: now))" },
                                 isCached: false, updatedAt: date)
    }
}
