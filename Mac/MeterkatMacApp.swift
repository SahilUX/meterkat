// Meterkat for Mac: shows the local companion's usage snapshot in a window,
// and as stacked bars in the menu bar with per-window bars or graphs in its
// popover. Settings holds the menu bar options and the iPhone pairing QR code. The Xcode target MeterkatMac builds it
// from Mac/ and Shared/.

import AppKit
import SwiftUI

/// Handles the `--render-icon`, `--render-panel`, `--render-window` and `--render-machines`
/// preview modes (see RenderPreviews.swift) before starting the app.
/// `--background` (the login item) starts without opening the window.
@main
@MainActor
enum Launcher {
    static func main() {
        Prefs.register()
        let arguments = CommandLine.arguments
        func value(after flag: String) -> String? {
            arguments.firstIndex(of: flag).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        }
        let scale = CGFloat(value(after: "--scale").flatMap(Double.init) ?? 2)
        if let path = value(after: "--render-icon") {
            IconPreview.run(path: path, scale: scale)
        }
        if let path = value(after: "--render-panel") {
            PanelPreview.run(path: path, scale: scale, graph: arguments.contains("--graph"),
                             dark: arguments.contains("--dark"), expand: value(after: "--expand"))
        }
        if let path = value(after: "--render-window") {
            PanelPreview.run(path: path, scale: scale, graph: arguments.contains("--graph"),
                             dark: arguments.contains("--dark"), expand: value(after: "--expand"), window: true)
        }
        if let path = value(after: "--render-setup") {
            SetupPreview.run(path: path, step: value(after: path) ?? "welcome", scale: scale)
        }
        if let path = value(after: "--render-machines") {
            MachinesPreview.run(path: path, machine: value(after: "--machine"), scale: scale,
                                dark: arguments.contains("--dark"))
        }
        AppDelegate.launchedInBackground = arguments.contains("--background")
        MeterkatMacApp.main()
    }
}

struct MeterkatMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = CompanionModel()
    @StateObject private var machines = MachinesModel()
    @AppStorage(Prefs.showInMenuBar) private var showInMenuBar = true
    @AppStorage(Prefs.showInDock) private var showInDock = true
    @AppStorage(Prefs.iconStyle) private var iconStyle = IconStyle.combined
    @AppStorage(Prefs.showLogos) private var showLogos = true
    @AppStorage(Prefs.colored) private var colored = false
    @AppStorage(Prefs.barMode) private var barMode = BarMode.used
    @AppStorage(Prefs.hiddenProviders) private var hiddenProviders = ""

    var body: some Scene {
        Window("Meterkat", id: MainWindow.id) {
            DashboardView().environmentObject(model)
        }
        .defaultSize(width: 760, height: 680)
        // Opening the app shows the window (and setup, until it's done); a
        // login launch (`--background`) stays in the menu bar and Dock.
        .defaultLaunchBehavior(AppDelegate.launchedInBackground ? .suppressed : .presented)
        // Restoring an open window would override the login launch's .suppressed.
        .restorationBehavior(.disabled)
        .commands {
            CommandGroup(before: .toolbar) {
                Button("Refresh") { Task { await model.refresh() } }
                    .keyboardShortcut("r")
                Divider()
            }
        }
        .onChange(of: showInDock) { AppDelegate.applyActivationPolicy() }

        Settings {
            SettingsView().environmentObject(model).environmentObject(machines)
        }

        // Every provider when Combined, the first one when Separate, or a
        // placeholder when there's nothing to show.
        MenuBarExtra(isInserted: mainItemInserted) {
            PanelView().environmentObject(model)
        } label: {
            label(for: mainStacks)
        }
        .menuBarExtraStyle(.window)

        // Separate mode gives the other providers items of their own. Scenes
        // can't be generated from data, so there's one per known provider
        // (ProviderUsage.order).
        providerItem("claude")
        providerItem("openai")
        providerItem("opencode")
        providerItem("openrouter")
        providerItem("copilot")
        providerItem("gemini")
        providerItem("cursor")
        providerItem("zai")
        providerItem("kimi")
        providerItem("minimax")
        providerItem("bailian")
        providerItem("deepseek")
    }

    /// Command-dragging the item out of the menu bar turns "Show in menu
    /// bar" off, and the Dock icon back on so the app stays reachable.
    private var mainItemInserted: Binding<Bool> {
        Binding(
            get: { showInMenuBar },
            set: { inserted in
                guard !inserted, showInMenuBar else { return }
                showInMenuBar = false
                showInDock = true
            }
        )
    }

    private var stacks: [IconStack] {
        model.iconStacks(mode: barMode, hidden: Prefs.ids(hiddenProviders))
    }

    /// Everything when Combined; when Separate, the first provider plus any
    /// a newer companion added that have no item of their own.
    private var mainStacks: [IconStack] {
        guard iconStyle == .separate else { return stacks }
        let separate = separateIDs
        return stacks.filter { !separate.contains($0.providerID) }
    }

    private var options: IconOptions {
        IconOptions(showLogos: showLogos, colored: colored, dimmed: model.state != .online)
    }

    /// Providers shown as a menu bar item of their own: all but the first,
    /// which the main item shows.
    private var separateIDs: Set<String> {
        guard showInMenuBar, iconStyle == .separate else { return [] }
        return Set(stacks.dropFirst().map(\.providerID)).intersection(ProviderUsage.order)
    }

    private func providerItem(_ id: String) -> some Scene {
        let isInserted = Binding(
            get: { separateIDs.contains(id) },
            set: { inserted in
                // The user Command-dragged it out of the menu bar.
                if !inserted, separateIDs.contains(id) {
                    hiddenProviders = Prefs.raw(Prefs.ids(hiddenProviders).union([id]))
                }
            }
        )
        return MenuBarExtra(isInserted: isInserted) {
            PanelView().environmentObject(model)
        } label: {
            label(for: stacks.filter { $0.providerID == id })
        }
        .menuBarExtraStyle(.window)
    }

    @ViewBuilder
    private func label(for stacks: [IconStack]) -> some View {
        if let image = MenuBarIcon.image(for: stacks, options: options) {
            Image(nsImage: image)
        } else {
            Image(systemName: "gauge.with.dots.needle.50percent")
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set from `--background` before the app starts.
    static var launchedInBackground = false

    /// A Dock icon and app menu, or only the menu bar item. With "Show in
    /// Dock" off the app still takes a Dock icon while one of its windows is
    /// open, so the window can come to the front (see `present`).
    @MainActor
    static func applyActivationPolicy() {
        NSApp.setActivationPolicy(showInDock || hasOpenWindow() ? .regular : .accessory)
        // Leaving the Dock deactivates the app; keep Settings in front.
        NSApp.activate()
    }

    /// Opens the main window or Settings from the menu bar panel.
    ///
    /// A menu bar only app (`.accessory`) can't bring a new window to the
    /// front: on macOS 27 (seen on 27.0.1) it doesn't
    /// show it at all. So the app becomes a regular app first, the way
    /// menu bar apps with a "keep in Dock" option do, and goes back to the
    /// menu bar when its last window closes (`windowWillClose`).
    @MainActor
    static func present(_ open: () -> Void) {
        dismissPanel()
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate()
        open()
        // The window exists after this run loop turn.
        DispatchQueue.main.async {
            NSApp.activate()
            openWindows().first?.makeKeyAndOrderFront(nil)
        }
    }

    /// Closes the menu bar panel the button sits in, which would otherwise
    /// stay over the new window. It sends the panel an Escape key, the way a
    /// person would dismiss it: closing the panel window directly leaves the
    /// item thinking it's open, so the next click on it does nothing.
    @MainActor
    private static func dismissPanel() {
        guard let panel = NSApp.keyWindow, !panel.canBecomeMain,
              let escape = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
              ) else { return }
        panel.sendEvent(escape)
    }

    private static var showInDock: Bool {
        UserDefaults.standard.bool(forKey: Prefs.showInDock)
    }

    /// Visible document-style windows: the main window and Settings, not the
    /// menu bar panels, which can't become main. Front to back.
    @MainActor
    private static func openWindows(excluding closing: NSWindow? = nil) -> [NSWindow] {
        NSApp.orderedWindows.filter { $0 !== closing && $0.isVisible && $0.canBecomeMain }
    }

    @MainActor
    private static func hasOpenWindow() -> Bool { !openWindows().isEmpty }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Installed before the app had setup (by install.sh): nothing to set up.
        if Launchd.isInstalled, !UserDefaults.standard.bool(forKey: Prefs.setupDone) {
            UserDefaults.standard.set(true, forKey: Prefs.setupDone)
        }
        // A normal launch opens the window, which needs a regular app to come
        // forward; the login launch stays in the menu bar.
        let regular = Self.showInDock || !Self.launchedInBackground
        NSApp.setActivationPolicy(regular ? .regular : .accessory)
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowWillClose(_:)),
            name: NSWindow.willCloseNotification, object: nil
        )
    }

    /// A launch that ended up opening no window goes back to the menu bar.
    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            guard !Self.showInDock, !Self.hasOpenWindow() else { return }
            NSApp.setActivationPolicy(.accessory)
        }
    }

    /// The last window closing takes the Dock icon away again when "Show in
    /// Dock" is off.
    @MainActor @objc private func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing.canBecomeMain else { return }
        DispatchQueue.main.async {
            guard !Self.showInDock, Self.openWindows(excluding: closing).isEmpty,
                  NSApp.activationPolicy() != .accessory else { return }
            NSApp.setActivationPolicy(.accessory)
        }
    }

    /// Closing the window leaves the app in the menu bar or the Dock.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
