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
            .background(Brand.ink.opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.4),
                        in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .scaleEffect(isEnabled && configuration.isPressed ? 0.98 : 1)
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
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.4)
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

    /// Pins a page's one destructive action to the bottom, above the tab bar, alone on the
    /// ground, the way `pinnedPrimaryAction` pins a form's CTA. A last list row would sit
    /// under the floating tab bar whenever the page doesn't scroll to its end.
    func pinnedDestructiveAction(_ action: DestructiveAction?) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            if let action {
                action
                    .fittingBesideFold(maxWidth: DuoColumn.width - 2 * DuoColumn.padding)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 8)
                    .background(Brand.ground)
            }
        }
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
        let seconds = max(0, SafeNumber.limited(now.timeIntervalSince(date)))
        if seconds < 60 { return "just now" }
        if seconds < 3_600 { return "\(SafeNumber.int(seconds / 60)) min ago" }
        if seconds < 2 * 86_400 { return "\(SafeNumber.int(seconds / 3_600)) hr ago" }
        return "\(SafeNumber.int(seconds / 86_400)) days ago"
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

// MARK: - Native chrome

/// App-only appearances. Keep TabView and NavigationStack in charge of safe
/// areas, swipe back, accessibility and the Duo's vertical tab placement.
@MainActor
enum PhoneChrome {
    static func configure() {
        let ink = UIColor(Brand.ink)
        let secondary = UIColor(Brand.inkSecondary)
        let ground = UIColor(Brand.ground)

        let tabs = UITabBarAppearance()
        tabs.configureWithOpaqueBackground()
        tabs.backgroundColor = ground
        tabs.shadowColor = .clear
        tabs.selectionIndicatorTintColor = .clear
        // A fixed size, as the system's own tab labels are: at accessibility sizes the Large Content
        // Viewer shows the item when it's held, so the bar keeps its height.
        let label = UIFont(name: Brand.Face.medium.rawValue, size: 11) ?? .systemFont(ofSize: 11, weight: .medium)
        for item in [tabs.stackedLayoutAppearance, tabs.inlineLayoutAppearance, tabs.compactInlineLayoutAppearance] {
            item.normal.iconColor = secondary
            item.normal.titleTextAttributes = [.foregroundColor: secondary, .font: label]
            item.selected.iconColor = ink
            item.selected.titleTextAttributes = [.foregroundColor: ink, .font: label]
        }
        UITabBar.appearance().standardAppearance = tabs
        UITabBar.appearance().scrollEdgeAppearance = tabs
        UITabBar.appearance().tintColor = ink
        UITabBar.appearance().unselectedItemTintColor = secondary

        let navigation = UINavigationBarAppearance()
        navigation.configureWithOpaqueBackground()
        navigation.backgroundColor = ground
        navigation.shadowColor = .clear
        navigation.titleTextAttributes = [.foregroundColor: ink]
        UINavigationBar.appearance().standardAppearance = navigation
        UINavigationBar.appearance().scrollEdgeAppearance = navigation
        UINavigationBar.appearance().compactAppearance = navigation
        UINavigationBar.appearance().compactScrollEdgeAppearance = navigation
        UINavigationBar.appearance().tintColor = ink

        UISegmentedControl.appearance().selectedSegmentTintColor = ink
        styleSegments(for: UIApplication.shared.preferredContentSizeCategory)
        if textSizeObserver == nil {
            textSizeObserver = NotificationCenter.default.addObserver(
                forName: UIContentSizeCategory.didChangeNotification, object: nil, queue: .main
            ) { note in
                let category = note.userInfo?[UIContentSizeCategory.newValueUserInfoKey] as? UIContentSizeCategory
                MainActor.assumeIsolated {
                    styleSegments(for: category ?? UIApplication.shared.preferredContentSizeCategory,
                                  restyleExisting: true)
                }
            }
        }
        UIRefreshControl.appearance().tintColor = ink
    }

    private static var textSizeObserver: NSObjectProtocol?

    /// Native segmented pickers don't use SwiftUI's font or tint for all states. Their titles follow
    /// Dynamic Type up to a cap, so the control stays one row high at accessibility sizes. When the
    /// text size changes, the appearance is set again for new controls, and the controls already in
    /// a window, which the appearance doesn't reach, are restyled directly.
    private static func styleSegments(for category: UIContentSizeCategory, restyleExisting: Bool = false) {
        let base = UIFont(name: Brand.Face.medium.rawValue, size: 15) ?? .systemFont(ofSize: 15, weight: .medium)
        let metrics = UIFontMetrics(forTextStyle: .subheadline)
        // Before the first scene connects the category can still be unspecified; then the metrics
        // read the current traits themselves.
        let font = category == .unspecified
            ? metrics.scaledFont(for: base, maximumPointSize: 24)
            : metrics.scaledFont(for: base, maximumPointSize: 24,
                                 compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
        let normal: [NSAttributedString.Key: Any] = [.foregroundColor: UIColor(Brand.ink), .font: font]
        let selected: [NSAttributedString.Key: Any] = [.foregroundColor: UIColor(Brand.ground), .font: font]
        let segments = UISegmentedControl.appearance()
        segments.setTitleTextAttributes(normal, for: .normal)
        segments.setTitleTextAttributes(selected, for: .selected)
        guard restyleExisting else { return }
        func restyle(_ view: UIView) {
            if let control = view as? UISegmentedControl {
                control.setTitleTextAttributes(normal, for: .normal)
                control.setTitleTextAttributes(selected, for: .selected)
                // New titles don't change the control's size on their own: ask it, and each view
                // above it up to the window, to measure and lay out again so it grows or shrinks.
                var next: UIView? = control
                while let current = next, !(current is UIWindow) {
                    current.invalidateIntrinsicContentSize()
                    current.setNeedsLayout()
                    next = current.superview
                }
                return
            }
            view.subviews.forEach(restyle)
        }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.windows.forEach(restyle)
        }
    }
}

extension View {
    /// The native title remains available for Back and navigation semantics;
    /// the visible inline title uses Archivo and follows Dynamic Type.
    func brandNavigationTitle(_ title: String) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title)
                        .brandFont(.label)
                        .foregroundStyle(Brand.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .accessibilityAddTraits(.isHeader)
                }
            }
    }

    /// For a page whose `PageHeader` is its large title: the native title stays for
    /// Back and navigation semantics, but the bar shows no second, smaller copy of it,
    /// and the header starts right under the bar.
    func brandHeaderPage(_ title: String) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
                }
            }
            .contentMargins(.top, 0, for: .scrollContent)
    }

    /// Sheets set their own tint so controls also work when presented from onboarding.
    func brandSheet() -> some View {
        tint(Brand.ink)
            .presentationBackground(Brand.ground)
            .presentationDragIndicator(.visible)
    }
}

/// A list page's large title, as the first row of its `List`: the one thing the page is
/// about at `title` size, then an optional muted line. `trailing` sits beside the title,
/// e.g. the pen that renames it.
struct PageHeader<Trailing: View>: View {
    var title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing

    init(_ title: String, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 4) {
                Text(title)
                    .brandFont(.title)
                    .foregroundStyle(Brand.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                trailing
                Spacer(minLength: 0)
            }
            if let subtitle { MetaText(subtitle) }
        }
        .padding(.top, 4)
        .listRowSeparator(.hidden)
        .brandRows()
    }
}

extension PageHeader where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil) {
        self.init(title, subtitle: subtitle) { EmptyView() }
    }
}

/// The last row of a sheet's list (no tab bar under it): its one destructive action, alone,
/// on the ground, held to a phone-sized column beside the iPhone Duo's fold. Pages inside
/// the tab bar use `pinnedDestructiveAction` instead.
struct DestructiveRow: View {
    let action: DestructiveAction

    var body: some View {
        Section {
            action
                .fittingBesideFold(maxWidth: DuoColumn.width - 2 * DuoColumn.padding)
                .frame(maxWidth: .infinity)
                .listRowInsets(EdgeInsets(top: 24, leading: 16, bottom: 16, trailing: 16))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        }
    }
}

/// A list page's add action: a plus at the top right (in the side bar on the iPhone Duo),
/// without the shared glass capsule on newer iOS.
struct PhoneAddToolbar: ToolbarContent {
    let accessibilityLabel: String
    let action: () -> Void

    var body: some ToolbarContent {
        if #available(iOS 26.0, *) {
            item.sharedBackgroundVisibility(.hidden)
        } else {
            item
        }
    }

    private var item: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button(action: action) {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlainActionStyle())
            .accessibilityLabel(accessibilityLabel)
        }
    }
}

/// A plain close target without the shared glass capsule on newer iOS.
struct PhoneDismissToolbar: ToolbarContent {
    @Environment(\.dismiss) private var dismiss

    var body: some ToolbarContent {
        if #available(iOS 26.0, *) {
            item.sharedBackgroundVisibility(.hidden)
        } else {
            item
        }
    }

    private var item: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            // The label itself is the 44 pt target, so the whole square takes the tap.
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlainActionStyle())
            .accessibilityLabel("Cancel")
        }
    }
}
