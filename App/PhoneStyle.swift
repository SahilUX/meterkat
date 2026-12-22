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
    /// Item lists (clients, devices, providers) pass 72 for the roomy row of 1f.8.
    func brandList(minRowHeight: CGFloat = 56) -> some View {
        listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Brand.ground)
            .brandFont(.body)
            .foregroundStyle(Brand.ink)
            .tint(Brand.amber)
            .toggleStyle(BrandToggleStyle())
            .listSectionSeparator(.hidden)
            .listRowSeparator(.hidden)
            // Switch and setting rows are 56 at least (1f.10); item lists ask for 72 (1f.8).
            .environment(\.defaultMinListRowHeight, minRowHeight)
    }

    /// Rows sit on the ground, not on a grouped box, with no divider lines (1f.8).
    func brandRows() -> some View {
        listRowBackground(Brand.ground)
            .listRowSeparator(.hidden)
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

/// Where to get the companion or the Mac app: the page's address, to type on the computer or
/// send there with the share sheet.
struct GetCompanion: View {
    private static let page = URL(string: "https://sahilsaleem.com/apps/meterkat")!
    var lead: String
    init(_ lead: String) { self.lead = lead }

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 12))
        VStack(alignment: .leading, spacing: 0) {
            Text(lead)
                .brandFont(.body)
                .foregroundStyle(Brand.ink)
                .fixedSize(horizontal: false, vertical: true)
            layout {
                Text(verbatim: "sahilsaleem.com/apps/meterkat")
                    .brandFont(.label)
                    .foregroundStyle(Brand.ink)
                    .textSelection(.enabled)
                    .minimumScaleFactor(0.8)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                ShareLink(item: Self.page) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(PlainActionStyle())
                .accessibilityLabel("Share the download page")
            }
            .frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - iPad window controls

extension View {
    /// Keeps a page that draws its own header clear of the iPad's window buttons, which float over
    /// the top leading corner (iPadOS 26 and later). Pages with a navigation bar don't need it: the
    /// system moves the bar's items aside. Does nothing on an iPhone.
    func clearsWindowControls() -> some View { modifier(ClearsWindowControls()) }
}

private struct ClearsWindowControls: ViewModifier {
    // The idiom says "phone" for an iPhone app running on an iPad; the model doesn't.
    private static let isPad = UIDevice.current.model.hasPrefix("iPad")
    @State private var inset: CGFloat = 0

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), Self.isPad {
            content
                .safeAreaPadding(.top, inset)
                // The corner inset is measured from the window's edge, so take off the safe area
                // the page already keeps.
                .onGeometryChange(for: CGFloat.self) {
                    max(0, $0.containerCornerInsets.topLeading.height - $0.safeAreaInsets.top)
                } action: { inset = $0 }
        } else {
            content
        }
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

        // Native tab and navigation bars retain platform layout and behavior.
        UITabBar.appearance().tintColor = UIColor(Brand.amber)
        UINavigationBar.appearance().tintColor = UIColor(Brand.amber)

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
        tint(Brand.amber)
            .brandContext(.phoneSheet)
            .presentationBackground(Brand.raised)
            .presentationCornerRadius(28)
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

/// Shared in-page choice control. Navigation remains native.
struct BrandSegmentedControl<Value: Hashable>: View {
    let title: String
    let options: [(Value, String)]
    @Binding var selection: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var indicator

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.0) { value, label in
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { selection = value }
                } label: {
                    Text(label)
                        .font(.custom(Brand.Face.semiBold.rawValue, size: 16, relativeTo: .body))
                        .foregroundStyle(selection == value ? Brand.ground : Brand.ink)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background {
                            if selection == value {
                                RoundedRectangle(cornerRadius: 10).fill(Brand.ink)
                                    .matchedGeometryEffect(id: "selection", in: indicator)
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(title), \(label)")
                .accessibilityAddTraits(selection == value ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Switch (1f.10)

/// The brand switch: a 52 by 32 track, radius 16, with a 24 thumb inset 4. Off: `surface`
/// track and ink thumb. On: amber track and `onAmber` thumb, sliding 20 in 220 ms. The
/// whole row toggles; VoiceOver hears a native switch.
struct BrandToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.22)) {
                configuration.isOn.toggle()
            }
        } label: {
            HStack(spacing: 12) {
                configuration.label
                    .frame(maxWidth: .infinity, alignment: .leading)
                BrandSwitchTrack(isOn: configuration.isOn)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
    }
}

/// The drawn part of the brand switch.
struct BrandSwitchTrack: View {
    let isOn: Bool

    var body: some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule()
                .fill(isOn ? Brand.amber : Brand.surface)
            Circle()
                .fill(isOn ? Brand.onAmber : Brand.ink)
                .frame(width: 24, height: 24)
                .padding(4)
        }
        .frame(width: 52, height: 32)
        .accessibilityHidden(true)
    }
}
