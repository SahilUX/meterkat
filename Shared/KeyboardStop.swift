import SwiftUI

extension View {
    /// `buttonStyle(_:)` for a button the Mac's Tab key always reaches. Elsewhere it is `buttonStyle(_:)`.
    /// `ring` is the corner radius of the focus ring.
    @ViewBuilder
    func keyButtonStyle<Style: ButtonStyle>(_ style: Style, ring: CGFloat = 8) -> some View {
        #if os(macOS)
        buttonStyle(KeyButtonStyle(style: style, ring: ring))
        #else
        buttonStyle(style)
        #endif
    }

    /// `buttonStyle(.plain)`, with the same difference.
    @ViewBuilder
    func keyPlainButtonStyle() -> some View {
        #if os(macOS)
        keyButtonStyle(BareButtonStyle())
        #else
        buttonStyle(.plain)
        #endif
    }

    /// A link the Mac's Tab key always reaches.
    @ViewBuilder
    func keyLink(_ url: URL) -> some View {
        #if os(macOS)
        modifier(KeyLink(url: url))
        #else
        self
        #endif
    }
}

#if os(macOS)
import AppKit

/// Whether the keyboard was the last thing used to get around, so focus rings show for it and
/// never after a click.
@MainActor
final class KeyboardUse: ObservableObject {
    static let shared = KeyboardUse()
    @Published private(set) var isCurrent = false
    /// What Escape does in a window before anything else there, once. A key press handler is too late:
    /// a `.cancelAction` button and a popover both take Escape first.
    var escape: (window: NSWindow?, action: () -> Void)?

    /// Tab, Return, Space, Escape, Home, End, Page Up, Page Down and the arrows.
    private static let keys: Set<UInt16> = [48, 36, 76, 49, 53, 115, 119, 116, 121, 123, 124, 125, 126]

    private init() {
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            MainActor.assumeIsolated { () -> NSEvent? in
                guard let self else { return event }
                let keyboard = event.type == .keyDown
                if keyboard && !Self.keys.contains(event.keyCode) { return event }
                if self.isCurrent != keyboard { self.isCurrent = keyboard }
                guard keyboard, event.keyCode == 53, let escape = self.escape, escape.window === NSApp.keyWindow else {
                    return event
                }
                self.escape = nil
                escape.action()
                return nil
            }
        }
    }
}

extension EnvironmentValues {
    /// Set on a disabled page while something else is drawn over it in the same window, such as a
    /// graph's detail: nothing on the page is a stop, and focus comes back to it afterwards.
    @Entry var isCoveredForKeyboard = false
}

extension View {
    /// Makes this a stop for Tab and Shift-Tab whether or not macOS "Keyboard navigation" is on, with
    /// the system focus ring while the keyboard is in use. Space and Return run `action`.
    ///
    /// macOS only gives buttons a Tab stop when that setting is on, and it is off by default. The
    /// `.edit` interaction is the one it always allows.
    func keyboardStop(ring: CGFloat = 8, isStop: Bool = true, onFocus: ((Bool) -> Void)? = nil,
                      action: (() -> Void)? = nil) -> some View {
        modifier(KeyboardStop(ring: ring, isStop: isStop, onFocus: onFocus, action: action))
    }

    /// Up and Down move between the rows of a list, stopping at its ends.
    func arrowKeysMoveRows(isFirst: Bool, isLast: Bool) -> some View {
        onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
            guard press.modifiers.isDisjoint(with: [.option, .command, .control, .shift]) else { return .ignored }
            let window = NSApp.keyWindow
            if press.key == .upArrow {
                if !isFirst { window?.selectPreviousKeyView(nil) }
            } else if !isLast {
                window?.selectNextKeyView(nil)
            }
            return .handled
        }
    }
}

private struct KeyboardStop: ViewModifier {
    let ring: CGFloat
    let isStop: Bool
    let onFocus: ((Bool) -> Void)?
    let action: (() -> Void)?

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isCoveredForKeyboard) private var isCovered
    @ObservedObject private var keyboard = KeyboardUse.shared
    @FocusState private var focused: Bool
    /// It had focus when the page was covered, and takes it back afterwards.
    @State private var resumes = false

    func body(content: Content) -> some View {
        content
            .disabled(!isEnabled)
            .contentShape(.focusEffect, RoundedRectangle(cornerRadius: ring, style: .continuous))
            // One disabled while it has focus, such as Refresh, keeps its place in the Tab order.
            .focusable(isStop && !isCovered && (isEnabled || focused), interactions: .edit)
            .focused($focused)
            .focusEffectDisabled(!keyboard.isCurrent)
            .onKeyPress(keys: [.space, .return], phases: .down) { _ in
                guard let action, isEnabled else { return .ignored }
                action()
                return .handled
            }
            .background { if focused && keyboard.isCurrent { ScrollIntoView() } }
            .onChange(of: focused) { _, hasFocus in
                if hasFocus {
                    resumes = false
                } else {
                    resumes = isCovered
                }
                onFocus?(hasFocus)
            }
            .onChange(of: isCovered) { _, covered in
                guard !covered, resumes else { return }
                resumes = false
                focused = true
            }
            // Read above, and applied to `content` again there.
            .environment(\.isEnabled, true)
    }
}

/// Scrolls the scroll views it is in until it shows. SwiftUI doesn't follow the focus on the Mac.
private struct ScrollIntoView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // It has no frame until the layout after this.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                self.scrollToVisible(self.bounds.insetBy(dx: -8, dy: -24))
            }
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

struct KeyButtonStyle<Style: ButtonStyle>: PrimitiveButtonStyle {
    let style: Style
    let ring: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        Button(configuration)
            .buttonStyle(style)
            // One stop, not two, when "Keyboard navigation" is on.
            .focusable(false)
            .keyboardStop(ring: ring) { configuration.trigger() }
    }
}

/// `.plain` as a `ButtonStyle`, so `KeyButtonStyle` can wrap it.
struct BareButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

private struct KeyLink: ViewModifier {
    let url: URL
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content.focusable(false).keyboardStop { openURL(url) }
    }
}
#endif
