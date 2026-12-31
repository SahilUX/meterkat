import CoreText
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif

/// Meterkat's visual system: colour tokens, type roles and the bundled
/// Archivo fonts. `docs/design-system.md` is the spec; keep the values here
/// identical to its tables.
enum Brand {
    // MARK: Colour

    /// Every owned content background. Never off-white or grey.
    static let ground = Color(light: 0xFFFFFF, dark: 0x111111)
    /// Text, graph strokes, icons, primary button fill.
    static let ink = Color(light: 0x111111, dark: 0xFFFFFF)
    /// Metadata, axis labels, captions.
    static let inkSecondary = Color(light: 0x5C5C5C, dark: 0xA3A3A3)
    /// Graph gridlines and baselines only. Never an outline around a box.
    static let inkFaint = Color(light: 0x111111, lightAlpha: 0.10, dark: 0xFFFFFF, darkAlpha: 0.14)
    /// Selected provider, alert and notice fills, the graph's "now" point.
    /// Never a text colour.
    static let amber = Color(light: 0xFFB000, dark: 0xFFB000)
    /// The area under a graph's actual line: amber at 28% (light) or 34% (dark).
    static let amberArea = Color(light: 0xFFB000, lightAlpha: 0.28, dark: 0xFFB000, darkAlpha: 0.34)
    /// Text and icons on amber. White on amber is forbidden.
    static let onAmber = Color(light: 0x111111, dark: 0x111111)
    /// Only for sheets or drawers that need a raised surface.
    static let surface = Color(light: 0xF2F2F2, dark: 0x1E1E1E)
    /// Fill of the one destructive button on a page (remove, delete, revoke).
    /// Also error text. Never a fill behind body text on the ground.
    static let danger = Color(light: 0xC8102E, dark: 0xFF6B7D)
    /// Text and icons on `danger`: white in light, ink in dark.
    static let onDanger = Color(light: 0xFFFFFF, dark: 0x111111)
    /// Error boxes and the fill of a field in error.
    static let dangerTint = Color(light: 0xFDE2E7, dark: 0x4A1521)

    /// Sheets and dialogs, separate from control fills.
    static let raised = Color(light: 0xFFFFFF, dark: 0x1E1E1E)
    /// Keyboard focus ring, and the focused text field's ring.
    static let focus = Color(light: 0x1F35C9, dark: 0xC6E33A)
    /// Dims the page behind a dialog.
    static let scrim = Color(light: 0x000000, lightAlpha: 0.5, dark: 0x000000, darkAlpha: 0.6)

    // MARK: Fonts

    /// PostScript names of the static cuts in `Shared/Fonts/`.
    enum Face: String, CaseIterable {
        case display = "ArchivoExtraCondensed-Black"
        case regular = "Archivo-Regular"
        case medium = "Archivo-Medium"
        case semiBold = "Archivo-SemiBold"
    }

    /// Registers the bundled fonts for this process. Call once at launch from
    /// every app and extension; later calls do nothing. Works without
    /// `UIAppFonts` / `ATSApplicationFontsPath`, so widgets get the fonts too.
    /// A font that can't be found or registered falls back to the system font.
    static func registerFonts() {
        _ = fontRegistration
    }

    /// The faces that resolved to an installed font after registration.
    static var registeredFaces: [Face] {
        registerFonts()
        return Face.allCases.filter { face in
            let font = CTFontCreateWithName(face.rawValue as CFString, 12, nil)
            return CTFontCopyPostScriptName(font) as String == face.rawValue
        }
    }

    private static let fontRegistration: Void = {
        let bundles = [Bundle.main, Bundle(for: BrandBundleToken.self)]
        for face in Face.allCases {
            guard let url = bundles.lazy.compactMap({ $0.url(forResource: face.rawValue, withExtension: "ttf") }).first
            else { continue }
            // Fails harmlessly when another copy registered it already.
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }()
}

/// Finds the bundle Brand.swift is compiled into (an app, an extension or the test bundle).
private final class BrandBundleToken {}

// MARK: - Type roles

/// Where text is drawn, which picks the size from the spec's type table.
enum BrandContext: Equatable {
    case phone
    case phoneSheet
    case macWindow
    case macPopover
    case watch
    case widget

    /// The default for the platform this was built for.
    static var platformDefault: BrandContext {
        #if os(watchOS)
        return .watch
        #elseif os(macOS)
        return .macWindow
        #else
        return .phone
        #endif
    }
}

enum BrandRole: CaseIterable {
    /// A window's percentage.
    case number
    /// A screen heading.
    case title
    case section
    case body
    /// Buttons and row titles.
    case label
    case meta

    var face: Brand.Face {
        switch self {
        case .number, .title: return .display
        case .section: return .semiBold
        case .body, .meta: return .regular
        case .label: return .medium
        }
    }

    /// The Dynamic Type style the size scales with.
    var textStyle: Font.TextStyle {
        switch self {
        case .number, .title: return .largeTitle
        case .section: return .title3
        case .body, .label: return .body
        case .meta: return .footnote
        }
    }

    /// Whether figures are tabular, so values don't shift as they change.
    var usesTabularDigits: Bool {
        self == .number || self == .meta
    }

    /// Point size from the spec. `prominent` is the larger `number` size:
    /// the detail sheet on phone and Mac, medium and large widgets.
    func size(in context: BrandContext, prominent: Bool = false) -> CGFloat {
        switch (self, context) {
        case (.number, .phone), (.number, .phoneSheet): return prominent ? 96 : 40
        // Mac has no detail size in the spec's table; its detail sheets use
        // the next step up so the number leads, as on phone.
        case (.number, .macWindow): return prominent ? 48 : 36
        case (.number, .macPopover): return prominent ? 36 : 30
        case (.number, .watch): return 36
        case (.number, .widget): return prominent ? 44 : 36

        case (.title, .phone): return 44
        case (.title, .phoneSheet): return 28
        case (.title, .macWindow): return 32
        case (.title, .macPopover): return 24
        case (.title, .watch): return 24
        case (.title, .widget): return 20

        case (.section, .phone), (.section, .phoneSheet): return 15
        case (.section, .macWindow): return 17
        case (.section, .macPopover): return 15
        case (.section, .watch): return 17
        case (.section, .widget): return 15

        case (.body, .phone), (.body, .phoneSheet): return 16
        case (.label, .phone), (.label, .phoneSheet): return 17
        case (.body, .macWindow), (.label, .macWindow): return 14
        case (.body, .macPopover), (.label, .macPopover): return 13
        case (.body, .watch), (.label, .watch): return 16
        case (.body, .widget), (.label, .widget): return 14

        case (.meta, .phone), (.meta, .phoneSheet): return 14
        case (.meta, .macWindow): return 12
        case (.meta, .macPopover): return 11
        case (.meta, .watch): return 14
        case (.meta, .widget): return 12
        }
    }

    /// The face to use: the condensed `title` gives way to Archivo-SemiBold at
    /// accessibility sizes so long words fit.
    func face(accessibilitySize: Bool) -> Brand.Face {
        self == .title && accessibilitySize ? .semiBold : face
    }
}

extension Font {
    /// A brand type role at its spec size, scaling with Dynamic Type.
    static func brand(_ role: BrandRole, _ context: BrandContext = .platformDefault,
                      prominent: Bool = false, accessibilitySize: Bool = false) -> Font {
        let font = Font.custom(role.face(accessibilitySize: accessibilitySize).rawValue,
                               size: role.size(in: context, prominent: prominent),
                               relativeTo: role.textStyle)
        return role.usesTabularDigits ? font.monospacedDigit() : font
    }
}

private struct BrandContextKey: EnvironmentKey {
    static let defaultValue = BrandContext.platformDefault
}

extension EnvironmentValues {
    /// Which column of the type table text in this view uses.
    var brandContext: BrandContext {
        get { self[BrandContextKey.self] }
        set { self[BrandContextKey.self] = newValue }
    }
}

extension View {
    /// Sets the type-table column for everything inside, e.g. `.macPopover`.
    func brandContext(_ context: BrandContext) -> some View {
        environment(\.brandContext, context)
    }

    /// Applies a brand type role for the current context and text size.
    func brandFont(_ role: BrandRole, prominent: Bool = false) -> some View {
        modifier(BrandFontModifier(role: role, prominent: prominent))
    }
}

private struct BrandFontModifier: ViewModifier {
    let role: BrandRole
    let prominent: Bool
    @Environment(\.brandContext) private var context
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        content.font(.brand(role, context, prominent: prominent,
                            accessibilitySize: dynamicTypeSize.isAccessibilitySize))
    }
}

// MARK: - Adaptive colours

private extension Color {
    /// A colour from 0xRRGGBB values that follows light and dark appearance.
    init(light: UInt32, lightAlpha: Double = 1, dark: UInt32, darkAlpha: Double = 1) {
        #if os(watchOS)
        // watchOS is always dark.
        self = Color(.sRGB, red: Self.channel(dark, 16), green: Self.channel(dark, 8),
                     blue: Self.channel(dark, 0), opacity: darkAlpha)
        #elseif canImport(UIKit)
        self = Color(uiColor: UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let hex = isDark ? dark : light
            return UIColor(red: Self.channel(hex, 16), green: Self.channel(hex, 8),
                           blue: Self.channel(hex, 0), alpha: isDark ? darkAlpha : lightAlpha)
        })
        #else
        self = Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let hex = isDark ? dark : light
            return NSColor(srgbRed: Self.channel(hex, 16), green: Self.channel(hex, 8),
                           blue: Self.channel(hex, 0), alpha: isDark ? darkAlpha : lightAlpha)
        })
        #endif
    }

    static func channel(_ hex: UInt32, _ shift: UInt32) -> CGFloat {
        CGFloat((hex >> shift) & 0xFF) / 255
    }
}

// MARK: - Page actions (docs/design-system.md, "Page rules")

/// The one destructive action on a page (remove, delete, revoke): a red fill
/// with white text and a trash icon, full width, alone at the bottom of the
/// page. The caller asks to confirm before acting.
struct DestructiveButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var fullWidth = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brandFont(.label)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(Brand.onDanger)
            .padding(.horizontal, 16)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: fullWidth ? 52 : 44)
            .background(Brand.danger.opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.4),
                        in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .scaleEffect(isEnabled && configuration.isPressed ? 0.98 : 1)
    }
}

/// A destructive button that confirms first: "Remove client" with a trash
/// icon, then a confirmation naming the thing it removes.
struct DestructiveAction: View {
    let title: String
    /// The confirmation's title, e.g. "Remove Studio Mac?".
    let confirmTitle: String
    /// One sentence on what happens, shown in the confirmation.
    var message: String? = nil
    var icon = "trash"
    var fullWidth = true
    let action: () -> Void
    @State private var confirming = false

    var body: some View {
        Button {
            confirming = true
        } label: {
            Label(title, systemImage: icon)
                .labelStyle(.titleAndIcon)
        }
        .keyButtonStyle(DestructiveButtonStyle(fullWidth: fullWidth), ring: 26)
        .accessibilityAddTraits(.isButton)
        #if os(iOS)
        // A brand dialog over a scrim, not the system action sheet. The cover itself
        // appears without the system slide; the dialog animates its own entrance.
        .fullScreenCover(isPresented: $confirming) {
            ConfirmDialog(title: confirmTitle, message: message, actionTitle: title,
                          isDestructive: true, onCancel: { dismissConfirm() },
                          onConfirm: { Haptics.play(.warning); dismissConfirm(); action() })
                .presentationBackground(.clear)
        }
        .transaction(value: confirming) { $0.disablesAnimations = true }
        #elseif os(macOS)
        // macOS shows the same dialog content as a window sheet.
        .sheet(isPresented: $confirming) {
            ConfirmDialog(title: confirmTitle, message: message, actionTitle: title,
                          isDestructive: true, showsScrim: false, onCancel: { confirming = false },
                          onConfirm: { confirming = false; action() })
        }
        #else
        .confirmationDialog(confirmTitle, isPresented: $confirming, titleVisibility: .visible) {
            Button(title, role: .destructive, action: action)
            Button("Cancel", role: .cancel) {}
        } message: {
            if let message { Text(message) }
        }
        #endif
    }

    #if os(iOS)
    private func dismissConfirm() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { confirming = false }
    }
    #endif
}

#if os(iOS) || os(macOS)
/// A confirm dialog (1f.11): a question naming the thing, one sentence on what happens,
/// then the one filled action with Cancel as a text action under it. Cancel answers
/// Escape. On iOS it sits centred over a scrim; on macOS it is a window sheet's content.
struct ConfirmDialog: View {
    let title: String
    var message: String?
    let actionTitle: String
    var isDestructive = true
    var showsScrim = true
    let onCancel: () -> Void
    let onConfirm: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    /// Set by the first tap on an action, so a double tap can't run it twice.
    @State private var closing = false

    var body: some View {
        if showsScrim {
            ZStack {
                Brand.scrim
                    .ignoresSafeArea()
                    .opacity(shown ? 1 : 0)
                    .onTapGesture { close(then: onCancel) }
                    .accessibilityHidden(true)
                ViewThatFits(in: .vertical) {
                    card
                    ScrollView { card }
                }
                    .frame(maxWidth: 340)
                    .padding(.horizontal, 16)
                    .scaleEffect(shown || reduceMotion ? 1 : 0.92)
                    .opacity(shown ? 1 : 0)
            }
            .onAppear {
                withAnimation(reduceMotion ? nil : .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.3)) { shown = true }
            }
        } else {
            card.frame(width: 340)
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.custom(Brand.Face.display.rawValue, size: 28, relativeTo: .title))
                .foregroundStyle(Brand.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let message {
                Text(message)
                    .font(.custom(Brand.Face.regular.rawValue, size: 16, relativeTo: .body))
                    .foregroundStyle(Brand.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
            VStack(spacing: 4) {
                // Return never confirms a destructive action; Escape cancels.
                Button(actionTitle) { close(then: onConfirm) }
                .keyButtonStyle(DialogActionStyle(isDestructive: isDestructive), ring: 26)
                .keyboardShortcut(isDestructive ? nil : .defaultAction)
                Button("Cancel") { close(then: onCancel) }
                    .keyButtonStyle(DialogCancelStyle(), ring: 22)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.top, 20)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Brand.raised, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        // The VoiceOver two-finger scrub cancels, as it does on the system dialog.
        .accessibilityAction(.escape) { close(then: onCancel) }
    }

    private func close(then done: @escaping () -> Void) {
        guard !closing else { return }
        closing = true
        guard showsScrim, !reduceMotion else { done(); return }
        withAnimation(.easeOut(duration: 0.15)) { shown = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { done() }
    }
}

/// The dialog's one filled action: 52 tall, radius 26, danger or primary.
private struct DialogActionStyle: ButtonStyle {
    let isDestructive: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.custom(Brand.Face.semiBold.rawValue, size: 17, relativeTo: .body))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(isDestructive ? Brand.onDanger : Brand.ground)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background((isDestructive ? Brand.danger : Brand.ink).opacity(configuration.isPressed ? 0.85 : 1),
                        in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

/// Cancel under the dialog's action: plain ink words, a 44 tall target.
private struct DialogCancelStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.custom(Brand.Face.semiBold.rawValue, size: 16, relativeTo: .body))
            .foregroundStyle(Brand.ink)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
#endif

// MARK: - Text field (1f.12)

/// A field's label above it: Label style, ink. Never a placeholder as the label.
struct BrandFieldLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.custom(Brand.Face.semiBold.rawValue, size: 13, relativeTo: .footnote))
            .foregroundStyle(Brand.ink)
    }
}

/// A filled field: 48 tall at least, radius 12, `surface` fill, no outline, a 3 wide
/// `focus` ring 2 outside while typing goes there, `dangerTint` fill in error.
struct BrandFieldStyle: TextFieldStyle {
    var isError = false
    /// Room kept clear at the trailing edge for an overlaid control, such as a reveal eye.
    var trailingInset: CGFloat = 0

    // swiftlint:disable:next identifier_name
    func _body(configuration: TextField<Self._Label>) -> some View {
        BrandFieldBox(isError: isError, trailingInset: trailingInset) { configuration }
    }
}

extension TextFieldStyle where Self == BrandFieldStyle {
    static var brandField: BrandFieldStyle { BrandFieldStyle() }
}

/// The filled box behind a field, for a field with a trailing control (a reveal eye)
/// or one that isn't a `TextField`. Tracks focus on the content it wraps.
struct BrandFieldBox<Content: View>: View {
    var isError = false
    var multiline = false
    var trailingInset: CGFloat = 0
    @ViewBuilder var content: Content
    @FocusState private var focused: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        content
            .focused($focused)
            .textFieldStyle(.plain)
            .font(.custom(Brand.Face.regular.rawValue, size: 16, relativeTo: .body))
            .foregroundStyle(Brand.ink)
            .padding(.leading, 14)
            .padding(.trailing, 14 + trailingInset)
            .padding(.vertical, multiline ? 12 : 0)
            .frame(maxWidth: .infinity, minHeight: multiline ? 92 : 48, alignment: multiline ? .topLeading : .leading)
            // Taps on the padding focus the field; taps on the text itself stay with
            // the field, so cursor placement and selection keep working.
            .background {
                Color.clear
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .onTapGesture { focused = true }
            }
            .background(isError ? Brand.dangerTint : Brand.surface,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                if focused && isEnabled {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .inset(by: -3.5)
                        .stroke(ring, lineWidth: 3)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .opacity(isEnabled ? 1 : 0.4)
    }

    private var ring: Color {
        #if os(macOS)
        // The colour macOS draws the focus ring in on every other control here.
        Brand.ink.opacity(0.5)
        #else
        Brand.focus
        #endif
    }
}

/// Edit of a thing: a pen icon beside the thing it changes, e.g. a client's name.
struct EditIconButton: View {
    /// Spoken label, e.g. "Rename Studio Mac".
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "pencil")
                .font(.body.weight(.semibold))
                .foregroundStyle(Brand.ink)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .keyPlainButtonStyle()
        .accessibilityLabel(accessibilityLabel)
    }
}
