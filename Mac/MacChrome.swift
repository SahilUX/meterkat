import AppKit
import SwiftUI

// The Mac app's own chrome, drawn in the brand instead of the stock AppKit
// look: the window's sidebar and header, the Settings tab bar, switches,
// segmented choices and buttons. No system blue: selection is an amber fill
// with ink text, controls are ink.

enum MacChrome {
    /// Hover and control-track fill: ink at a low opacity. Not an outline and
    /// never behind graphs or rows at rest.
    static let wash = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.08) : NSColor(white: 0.067, alpha: 0.06)
    })
    /// The pressed state of `wash`.
    static let washStrong = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.16) : NSColor(white: 0.067, alpha: 0.12)
    })
    /// Room the window's traffic lights take at the top of a hidden title bar.
    static let titleBarHeight: CGFloat = 28
    static let corner: CGFloat = 8
}

extension View {
    /// The brand defaults for everything inside a Mac window or the popover:
    /// ink tint, brand switches and brand buttons for any button that doesn't
    /// pick its own style.
    func macBrandChrome() -> some View {
        tint(Brand.ink)
            .toggleStyle(.brandSwitch)
            .buttonStyle(BrandButtonStyle())
    }
}

extension View {
    /// Hides the title bar of the window this view is in, keeping the traffic
    /// lights, and lets the content run under them. For scenes that don't
    /// take `.windowStyle(.hiddenTitleBar)`: only About uses it. The title
    /// stays set for the Window menu and VoiceOver; it just isn't drawn.
    func hiddenTitleBar() -> some View {
        background(HiddenTitleBar())
    }
}

private struct HiddenTitleBar: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.styleMask.insert(.fullSizeContentView)
            window.isMovableByWindowBackground = true
        }
    }
}

// MARK: - Navigation (sidebar and Settings tabs)

/// One destination in a `BrandNav`.
struct BrandNavItem<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    let symbol: String
    /// Shown in the tooltip, e.g. "⌘1".
    var shortcut: String?

    var id: Value { value }
}

/// A brand navigation list: the sidebar (vertical) or the Settings tab bar
/// (horizontal). The selected item is an amber rounded rect with ink text
/// and glyph. It is one keyboard stop: the arrow keys move the selection,
/// as in a native sidebar list. VoiceOver reads each item as a selectable
/// button.
struct BrandNav<Value: Hashable>: View {
    enum Axis { case vertical, horizontal }

    let items: [BrandNavItem<Value>]
    @Binding var selection: Value
    var axis: Axis = .vertical
    var label: String

    @FocusState private var focused: Bool
    @State private var hovered: Value?

    var body: some View {
        switch axis {
        case .vertical: list
        case .horizontal:
            // The tab row scrolls sideways when the window is too narrow for
            // it, and keeps the selected tab in view. The padding leaves room
            // for the focus ring, which the scroll view would otherwise clip.
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    list.padding(4)
                }
                .onChange(of: selection, initial: true) { _, value in proxy.scrollTo(value) }
            }
        }
    }

    private var list: some View {
        layout {
            ForEach(items) { item in
                row(item).id(item.value)
            }
        }
        .focusable(interactions: .edit)
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(axis == .vertical ? .upArrow : .leftArrow) { move(-1) }
        .onKeyPress(axis == .vertical ? .downArrow : .rightArrow) { move(1) }
        .onKeyPress(.home) { select(items.first?.value) }
        .onKeyPress(.end) { select(items.last?.value) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private func layout<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        switch axis {
        case .vertical: VStack(alignment: .leading, spacing: 2, content: content)
        case .horizontal: HStack(spacing: 4, content: content)
        }
    }

    private func row(_ item: BrandNavItem<Value>) -> some View {
        let selected = item.value == selection
        let shape = RoundedRectangle(cornerRadius: MacChrome.corner, style: .continuous)
        return HStack(spacing: 8) {
            Image(systemName: item.symbol)
                .font(.system(size: 14, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .frame(width: 20)
            Text(item.title)
                .brandFont(.label)
                .lineLimit(1)
                .fixedSize()
            if axis == .vertical { Spacer(minLength: 0) }
        }
        .foregroundStyle(selected ? Brand.onAmber : Brand.ink)
        .padding(.horizontal, 10)
        .frame(height: 32)
        .frame(maxWidth: axis == .vertical ? .infinity : nil, alignment: .leading)
        .background {
            if selected {
                shape.fill(Brand.amber)
            } else if hovered == item.value {
                shape.fill(MacChrome.wash)
            }
        }
        // Keyboard focus: a 2 pt ink ring just outside the selected item.
        .overlay {
            if selected && focused {
                shape.inset(by: -3).stroke(Brand.ink, lineWidth: 2)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(shape)
        .onHover { hovered = $0 ? item.value : (hovered == item.value ? nil : hovered) }
        .onTapGesture {
            selection = item.value
            focused = true
        }
        .help(item.shortcut.map { "\(item.title) (\($0))" } ?? item.title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { selection = item.value }
    }

    private func move(_ step: Int) -> KeyPress.Result {
        guard let index = items.firstIndex(where: { $0.value == selection }) else { return .ignored }
        let next = min(max(index + step, 0), items.count - 1)
        selection = items[next].value
        return .handled
    }

    private func select(_ value: Value?) -> KeyPress.Result {
        guard let value else { return .ignored }
        selection = value
        return .handled
    }
}

/// The main window's sidebar: the app's identity, then the sections.
struct BrandSidebar: View {
    @Binding var section: MainSection
    var host: String

    static let width: CGFloat = 216

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(alignment: .center, spacing: 10) {
                AmberGaugeTile(size: 32)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Meterkat")
                        .font(.brand(.title, .macPopover))
                        .foregroundStyle(Brand.ink)
                    Text(host)
                        .brandFont(.meta)
                        .foregroundStyle(Brand.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .padding(.horizontal, 6)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Meterkat, \(host)")
            BrandNav(items: MainSection.allCases.enumerated().map { index, item in
                BrandNavItem(value: item, title: item.title, symbol: item.symbol, shortcut: "⌘\(index + 1)")
            }, selection: $section, label: "Sections")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.top, MacChrome.titleBarHeight + 20)
        .padding(.bottom, 16)
        .frame(width: Self.width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Brand.surface)
    }
}

// MARK: - Window header

/// The header row at the top of the window's content: back (when a page is
/// one level deep), the page's title in the display face with its edit pen
/// beside it; then the connection status, Refresh, Pair iPhone and the
/// page's own add button on the right.
struct WindowHeader<Leading: View, Accessory: View, Trailing: View>: View {
    @EnvironmentObject private var model: CompanionModel
    let title: String
    var now: Date = .now
    /// For renders: no live spinner.
    var isPreview = false
    @ViewBuilder var leading: Leading
    /// Beside the title: the pen that renames the thing the page is about.
    @ViewBuilder var accessory: Accessory
    /// The page's own action at the far right, e.g. + to add a machine.
    @ViewBuilder var trailing: Trailing
    @State private var showsPairing = false

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            leading
            Text(title)
                .brandFont(.title)
                .foregroundStyle(Brand.ink)
                .lineLimit(1)
                .truncationMode(.middle)
                .accessibilityAddTraits(.isHeader)
            accessory
            Spacer(minLength: 16)
            Group {
                if isPreview {
                    ConnectionStatus(now: now)
                } else {
                    // Keeps "Cached · 12 min ago" current.
                    TimelineView(.everyMinute) { ConnectionStatus(now: $0.date) }
                }
            }
            .padding(.trailing, 8)
            Button { Task { await model.refresh(force: true) } } label: {
                Image(systemName: "arrow.clockwise")
                    .rotationEffect(.degrees(model.isRefreshing && !isPreview ? 360 : 0))
                    .animation(model.isRefreshing && !isPreview
                               ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .default,
                               value: model.isRefreshing)
            }
            .buttonStyle(IconButtonStyle())
            .disabled(model.isRefreshing && !isPreview)
            .help("Refresh (⌘R)")
            .accessibilityLabel("Refresh")
            Button { showsPairing.toggle() } label: {
                Image(systemName: "qrcode")
            }
            .buttonStyle(IconButtonStyle(isOn: showsPairing))
            .help("Pair iPhone")
            .accessibilityLabel("Pair iPhone")
            .popover(isPresented: $showsPairing, arrowEdge: .bottom) {
                PairingSection()
                    .padding(16)
                    .frame(width: 300)
                    .background(Brand.ground)
                    .brandContext(.macWindow)
                    .macBrandChrome()
            }
            trailing
        }
        .frame(minHeight: 40)
    }
}

// MARK: - Buttons

/// A glyph-only action: an ink SF Symbol in a 32 pt square, with a wash on
/// hover and a stronger one while pressed or on.
struct IconButtonStyle: ButtonStyle {
    var isOn = false
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: MacChrome.corner, style: .continuous)
        configuration.label
            .font(.system(size: 15, weight: .medium))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(Brand.ink)
            .frame(width: 32, height: 32)
            .background {
                if configuration.isPressed || isOn {
                    shape.fill(MacChrome.washStrong)
                } else if hovering && isEnabled {
                    shape.fill(MacChrome.wash)
                }
            }
            .opacity(isEnabled ? 1 : 0.35)
            .contentShape(shape)
            .onHover { hovering = $0 }
    }
}

/// The default button in Meterkat's windows: a neutral secondary action in
/// plain `label` ink text, with no fill, box or outline at rest
/// (docs/design-system.md, "Page rules"). A wash shows just outside the text
/// on hover. The one primary action on a page uses `InkButtonStyle`, and the
/// one destructive action `DestructiveButtonStyle`.
struct BrandButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let small = controlSize == .small || controlSize == .mini
        configuration.label
            .brandFont(small ? .meta : .label)
            .labelStyle(BrandLabelStyle())
            .lineLimit(1)
            .foregroundStyle(Brand.ink)
            .opacity(isEnabled ? (configuration.isPressed ? 0.55 : 1) : 0.35)
            // Hover: a wash just outside the text, so the layout doesn't move.
            .background {
                if hovering && isEnabled {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(configuration.isPressed ? MacChrome.washStrong : MacChrome.wash)
                        .padding(.horizontal, -6)
                        .padding(.vertical, -3)
                }
            }
            .frame(minHeight: small ? 22 : 28)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

/// The one primary action of a window, sheet or flow, placed bottom-trailing
/// as on the Mac: an ink fill with ground-coloured text. `large` for a flow's
/// pinned footer (first-run setup). (`PrimaryButtonStyle` is the full-width
/// one, for the narrow popover.)
struct InkButtonStyle: ButtonStyle {
    var large = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: large ? 9 : 7, style: .continuous)
        configuration.label
            .brandFont(.label)
            .lineLimit(1)
            .foregroundStyle(Brand.ground)
            .padding(.horizontal, large ? 20 : 14)
            .frame(minWidth: large ? 112 : nil, minHeight: large ? 34 : 28)
            .background(Brand.ink.opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.3), in: shape)
            .contentShape(shape)
    }
}

/// A glyph and title with brand spacing.
struct BrandLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

// MARK: - Switch

/// An ink switch: an ink track with a ground-coloured knob when on, a wash
/// track when off. Native toggle semantics for VoiceOver and the keyboard
/// (Space toggles it once focused).
struct BrandSwitchStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { configuration.isOn.toggle() }
        } label: {
            HStack(spacing: 8) {
                // Every switch in the app sits in a row that names it, so the
                // label is only spoken (below), never drawn.
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(configuration.isOn ? Brand.ink : MacChrome.washStrong)
                        .frame(width: 32, height: 18)
                    Circle()
                        .fill(configuration.isOn ? Brand.ground : Brand.ink.opacity(0.55))
                        .frame(width: 14, height: 14)
                        .padding(2)
                }
                .contentShape(Capsule())
            }
        }
        .buttonStyle(SwitchPressStyle())
        .opacity(isEnabled ? 1 : 0.35)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
    }

    private struct SwitchPressStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.opacity(configuration.isPressed ? 0.8 : 1)
        }
    }
}

extension ToggleStyle where Self == BrandSwitchStyle {
    static var brandSwitch: BrandSwitchStyle { BrandSwitchStyle() }
}

// MARK: - Segmented choice

/// A segmented choice: plain ink labels on a wash track, the chosen one an
/// ink fill with ground-coloured text. The group is one keyboard stop, and
/// VoiceOver sees a native segmented picker.
struct BrandSegmented<Value: Hashable>: View {
    let label: String
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    @Environment(\.isEnabled) private var isEnabled
    @FocusState private var focused: Bool
    @State private var hovered: Value?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let selected = option.value == selection
                Text(option.title)
                    .brandFont(.label)
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(selected ? Brand.ground : Brand.ink)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 26)
                    .background {
                        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
                        if selected {
                            shape.fill(Brand.ink)
                        } else if hovered == option.value && isEnabled {
                            shape.fill(MacChrome.wash)
                        }
                    }
                    .contentShape(Rectangle())
                .onHover { hovered = $0 ? option.value : (hovered == option.value ? nil : hovered) }
                .onTapGesture {
                    guard isEnabled else { return }
                    selection = option.value
                    focused = true
                }
            }
        }
        .padding(2)
        .background(MacChrome.wash, in: RoundedRectangle(cornerRadius: MacChrome.corner, style: .continuous))
        .overlay {
            if focused && isEnabled {
                RoundedRectangle(cornerRadius: MacChrome.corner, style: .continuous)
                    .inset(by: -3).stroke(Brand.ink, lineWidth: 2)
                    .accessibilityHidden(true)
            }
        }
        .opacity(isEnabled ? 1 : 0.4)
        .fixedSize()
        .focusable(isEnabled, interactions: .edit)
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { move(-1) }
        .onKeyPress(.rightArrow) { move(1) }
        // VoiceOver gets a native segmented picker, which also reads as
        // dimmed inside a disabled group.
        .accessibilityRepresentation {
            Picker(label, selection: $selection) {
                ForEach(options, id: \.value) { option in
                    Text(option.title).tag(option.value)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    private func move(_ step: Int) -> KeyPress.Result {
        guard isEnabled, let index = options.firstIndex(where: { $0.value == selection }) else { return .ignored }
        let next = min(max(index + step, 0), options.count - 1)
        selection = options[next].value
        return .handled
    }
}
