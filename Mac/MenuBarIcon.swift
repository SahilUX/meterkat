import AppKit
import SwiftUI

// MARK: - Preferences

/// One menu bar item for all providers, or one per provider.
enum IconStyle: String, CaseIterable, Identifiable {
    case combined
    case separate

    var id: String { rawValue }
    var label: String { self == .combined ? "Combined" : "Separate" }
}

/// The app's light or dark appearance, or the system's.
enum AppTheme: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    static var saved: AppTheme {
        AppTheme(rawValue: UserDefaults.standard.string(forKey: Prefs.theme) ?? "") ?? .system
    }

    /// Sets every window's and the popover's appearance. Menu bar items keep the system's.
    @MainActor
    func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

/// UserDefaults keys for the app's settings.
enum Prefs {
    /// Where the app shows up. Settings keeps at least one of them on.
    static let showInMenuBar = "showInMenuBar"
    static let showInDock = "showInDock"
    /// Setup (installing the companion, choosing providers) has finished
    /// or was put off.
    static let setupDone = "setupDone"
    static let iconStyle = "menuBarIconStyle"
    static let showLogos = "menuBarShowLogos"
    static let colored = "menuBarColored"
    static let barMode = "barMode"
    static let panelStyle = "panelStyle"
    /// The main window's sidebar section (`MainSection`).
    static let mainSection = "mainSection"
    /// Whether the main window's sidebar shows (View > Hide Sidebar).
    static let sidebarShown = "mainSidebarShown"
    /// System, light or dark (`AppTheme`).
    static let theme = "appTheme"
    /// Comma-separated ids of providers left out of the menu bar, so
    /// providers added by a newer companion show up by default.
    static let hiddenProviders = "menuBarHiddenProviders"

    /// The swiftc-built "AI Usage Companion" app (up to 1.4) kept these
    /// settings under its own bundle id.
    private static let legacyDomain = "com.sahil627y9r.aiusage.companion"
    private static let migratedKey = "migratedLegacyPrefs"

    static func register() {
        UserDefaults.standard.register(defaults: [
            showInMenuBar: true,
            showInDock: true,
            iconStyle: IconStyle.combined.rawValue,
            showLogos: true,
            colored: false,
            barMode: BarMode.used.rawValue,
            panelStyle: UsageStyle.graph.rawValue,
            hiddenProviders: "",
            theme: AppTheme.system.rawValue,
            sidebarShown: true,
        ])
        migrateLegacy()
        DesignMigration.migratePanelStyle(defaults: .standard, styleKey: panelStyle)
    }

    /// Copies the old app's menu bar settings once, so they survive the move.
    private static func migrateLegacy() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: migratedKey) else { return }
        defaults.set(true, forKey: migratedKey)
        guard let legacy = defaults.persistentDomain(forName: legacyDomain) else { return }
        for key in [iconStyle, showLogos, colored, barMode, panelStyle, hiddenProviders] {
            if let value = legacy[key] { defaults.set(value, forKey: key) }
        }
    }

    static func ids(_ raw: String) -> Set<String> {
        Set(raw.split(separator: ",").map(String.init))
    }

    static func raw(_ ids: Set<String>) -> String {
        ids.sorted().joined(separator: ",")
    }
}

// MARK: - Menu bar icon

/// One provider's bars in the menu bar icon, top to bottom.
struct IconStack {
    struct Bar {
        var fill: Double      // 0...1, already adjusted for the bar mode
        var marker: Double?   // 0...1, already adjusted for the bar mode
    }

    var providerID: String
    /// For VoiceOver: "ChatGPT account 2", or only the provider's name.
    var name: String
    /// Which account this is, when the provider shows several.
    var number: Int?
    var bars: [Bar]
}

struct IconOptions {
    var showLogos: Bool
    var colored: Bool
    /// Data is stale (companion offline or failing).
    var dimmed: Bool
}

/// Draws the menu bar icon: for each provider an optional logo and a stack
/// of thin bars, one per window. The time marker is a 1pt notch through the
/// fill, or a solid tick when it sits on the track past the fill.
enum MenuBarIcon {
    static let height: CGFloat = 18
    static let barWidth: CGFloat = 26
    static let barGap: CGFloat = 2
    static let logoSize: CGFloat = 12
    static let logoGap: CGFloat = 3
    static let stackGap: CGFloat = 8
    static let badgeSize: CGFloat = 12
    static let badgeGap: CGFloat = 2
    static let trackAlpha: CGFloat = 0.3

    static func gaugeGlyph() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let transform = AffineTransform(scale: 18.0 / 66.0)
            NSColor.black.set()
            let arc = NSBezierPath()
            arc.appendArc(withCenter: NSPoint(x: 33, y: 39), radius: 24, startAngle: 180, endAngle: 360, clockwise: false)
            arc.lineWidth = 6.5 * 18.0 / 66.0
            arc.lineCapStyle = .round
            arc.transform(using: transform)
            arc.stroke()
            let needle = NSBezierPath()
            needle.move(to: NSPoint(x: 33, y: 39))
            needle.line(to: NSPoint(x: 42.8, y: 25.1))
            needle.lineWidth = 5 * 18.0 / 66.0
            needle.lineCapStyle = .round
            needle.transform(using: transform)
            needle.stroke()
            let hub = NSBezierPath(ovalIn: NSRect(x: 27.5, y: 33.5, width: 11, height: 11))
            hub.transform(using: transform)
            hub.fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Meterkat"
        return image
    }

    static func width(of stacks: [IconStack], options: IconOptions) -> CGFloat {
        let widths = stacks.map { stack -> CGFloat in
            guard options.showLogos else { return barWidth }
            return logoSize + (stack.number.map { badgeGap + badgeWidth($0) } ?? 0) + logoGap + barWidth
        }
        return widths.reduce(0, +) + CGFloat(max(stacks.count - 1, 0)) * stackGap
    }

    /// A circle, or a capsule from 10 up.
    private static func badgeWidth(_ number: Int) -> CGFloat {
        badgeSize + CGFloat(String(number).count - 1) * 5
    }

    /// The account number cut out of a filled circle, so it reads on any menu bar in a template image,
    /// which has no second colour to draw it in.
    private static func badgePath(_ number: Int, at origin: CGPoint) -> CGPath {
        let rect = CGRect(origin: origin, size: CGSize(width: badgeWidth(number), height: badgeSize))
        let digits = CGMutablePath()
        let font = NSFont.systemFont(ofSize: 10, weight: .bold)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(number), attributes: [.font: font]))
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &positions)
            for (glyph, position) in zip(glyphs, positions) {
                guard let path = CTFontCreatePathForGlyph(font, glyph, nil) else { continue }
                // Glyphs are drawn y-up, the icon y-down.
                digits.addPath(path, transform: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: position.x, ty: 0))
            }
        }
        let bounds = digits.boundingBoxOfPath
        var center = CGAffineTransform(translationX: rect.midX - bounds.midX, y: rect.midY - bounds.midY)
        let circle = CGPath(roundedRect: rect, cornerWidth: badgeSize / 2, cornerHeight: badgeSize / 2, transform: nil)
        return digits.copy(using: &center).map { circle.subtracting($0) } ?? circle
    }

    /// "Meterkat", followed by what it shows when a provider has numbered accounts.
    private static func spokenDescription(_ stacks: [IconStack]) -> String {
        guard stacks.contains(where: { $0.number != nil }) else { return "Meterkat" }
        return (["Meterkat"] + stacks.map(\.name)).joined(separator: ", ")
    }

    /// A template image (it follows the menu bar's light/dark appearance)
    /// unless `options.colored`; nil when there's nothing to show.
    static func image(for stacks: [IconStack], options: IconOptions) -> NSImage? {
        guard !stacks.isEmpty else { return nil }
        let size = NSSize(width: width(of: stacks, options: options), height: height)
        // The handler runs each time AppKit draws the image, in the appearance of the view it
        // draws into (the status button), so the scheme and `labelColor` follow the menu bar
        // and not whatever the app happened to be drawing in when the image was made.
        let image = NSImage(size: size, flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let appearance = NSAppearance.currentDrawing()
            let scheme: ColorScheme = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
            draw(stacks, options: options, ink: options.colored ? .labelColor : .black, scheme: scheme, in: context)
            return true
        }
        image.isTemplate = !options.colored
        image.accessibilityDescription = spokenDescription(stacks)
        return image
    }

    /// Draws at the origin of a y-down context. `ink` is the color of an
    /// uncolored (template) icon, and of the black and white marks when `options.colored`
    /// (it must read on the bar). `scheme` is the menu bar's appearance, which picks each
    /// provider's light or dark brand colour; the caller says it, because the drawing
    /// context's own appearance can differ from the bar's.
    static func draw(_ stacks: [IconStack], options: IconOptions, ink: NSColor, scheme: ColorScheme,
                     in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        if options.dimmed { context.setAlpha(0.5) }
        var x: CGFloat = 0
        for stack in stacks {
            let brand = options.colored && !UsageFormat.isMonochromeLogo(stack.providerID)
            let color = (brand ? NSColor(UsageFormat.providerTint(stack.providerID, scheme: scheme)) : ink).cgColor
            if options.showLogos {
                let rect = CGRect(x: x, y: (height - logoSize) / 2, width: logoSize, height: logoSize)
                context.addPath(ProviderLogoShape(providerID: stack.providerID).path(in: rect).cgPath)
                context.setFillColor(color)
                context.fillPath()
                x += logoSize
                if let number = stack.number {
                    context.addPath(badgePath(number, at: CGPoint(x: x + badgeGap, y: (height - badgeSize) / 2)))
                    context.fillPath()
                    x += badgeGap + badgeWidth(number)
                }
                x += logoGap
            }
            drawStack(stack.bars, x: x, color: color, in: context)
            x += barWidth + stackGap
        }
    }

    private static func drawStack(_ bars: [IconStack.Bar], x: CGFloat, color: CGColor, in context: CGContext) {
        // Fewer bars get a little thicker; whole points keep them crisp at 1x.
        let barHeight: CGFloat = bars.count > 2 ? 3 : 4
        let total = CGFloat(bars.count) * barHeight + CGFloat(bars.count - 1) * barGap
        var y = ((height - total) / 2).rounded(.down)
        for bar in bars {
            drawBar(bar, in: CGRect(x: x, y: y, width: barWidth, height: barHeight), color: color, context: context)
            y += barHeight + barGap
        }
    }

    private static func drawBar(_ bar: IconStack.Bar, in rect: CGRect, color: CGColor, context: CGContext) {
        let fill = min(max(bar.fill, 0), 1)
        let fillWidth = fill > 0 ? max((rect.width * fill).rounded(), 2) : 0
        let fillEnd = rect.minX + fillWidth
        let marker = bar.marker.map { position -> CGRect in
            let x = markerOffset(position, fillWidth: fillWidth, barWidth: rect.width)
            return CGRect(x: rect.minX + x, y: rect.minY, width: 1, height: rect.height)
        }

        context.saveGState()
        defer { context.restoreGState() }
        let radius = rect.height / 2
        context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.clip()
        if let marker, marker.minX < fillEnd {
            let notched = CGMutablePath()
            notched.addRect(rect)
            notched.addRect(marker)
            context.addPath(notched)
            context.clip(using: .evenOdd)
        }
        context.setFillColor(color.copy(alpha: color.alpha * trackAlpha) ?? color)
        context.fill(rect)
        context.setFillColor(color)
        context.fill(CGRect(x: rect.minX, y: rect.minY, width: fillEnd - rect.minX, height: rect.height))
        if let marker, marker.minX >= fillEnd {
            context.fill(marker)
        }
    }

    /// The marker's x in points from the bar's left edge. On the fill's last
    /// point or the track's first it would merge into the end of the fill,
    /// so it moves a point to keep fill (notch) or track (tick) on both sides.
    private static func markerOffset(_ position: Double, fillWidth: CGFloat, barWidth: CGFloat) -> CGFloat {
        let x = min(max((barWidth * position).rounded(.down), 1), barWidth - 2)
        let notch = fillWidth - 2, tick = fillWidth + 1
        guard x > notch, x < tick else { return x }
        if x == fillWidth - 1 {
            return notch >= 1 ? notch : tick
        }
        return tick <= barWidth - 2 ? tick : notch
    }
}
