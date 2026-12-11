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
    /// White text on it is 5.4:1. Never a text colour on the ground.
    static let danger = Color(light: 0xD11F1F, dark: 0xD11F1F)
    /// Text and icons on `danger`.
    static let onDanger = Color(light: 0xFFFFFF, dark: 0xFFFFFF)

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
        case (.number, .phone): return prominent ? 64 : 40
        // Mac has no detail size in the spec's table; its detail sheets use
        // the next step up so the number leads, as on phone.
        case (.number, .macWindow): return prominent ? 48 : 36
        case (.number, .macPopover): return prominent ? 36 : 30
        case (.number, .watch): return 36
        case (.number, .widget): return prominent ? 44 : 36

        case (.title, .phone): return 34
        case (.title, .macWindow): return 32
        case (.title, .macPopover): return 24
        case (.title, .watch): return 24
        case (.title, .widget): return 20

        case (.section, .phone): return 20
        case (.section, .macWindow): return 17
        case (.section, .macPopover): return 15
        case (.section, .watch): return 17
        case (.section, .widget): return 15

        case (.body, .phone), (.label, .phone): return 17
        case (.body, .macWindow), (.label, .macWindow): return 14
        case (.body, .macPopover), (.label, .macPopover): return 13
        case (.body, .watch), (.label, .watch): return 16
        case (.body, .widget), (.label, .widget): return 14

        case (.meta, .phone): return 14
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
    var fullWidth = true
    let action: () -> Void
    @State private var confirming = false

    var body: some View {
        Button {
            confirming = true
        } label: {
            Label(title, systemImage: "trash")
                .labelStyle(.titleAndIcon)
        }
        .buttonStyle(DestructiveButtonStyle(fullWidth: fullWidth))
        .confirmationDialog(confirmTitle, isPresented: $confirming, titleVisibility: .visible) {
            Button(title, role: .destructive, action: action)
            Button("Cancel", role: .cancel) {}
        } message: {
            if let message { Text(message) }
        }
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
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }
}
