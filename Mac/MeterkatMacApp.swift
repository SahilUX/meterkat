// Meterkat for Mac: shows the local companion's usage snapshot in a window
// and a menu bar popover, with every provider's windows as graphs, and live
// readouts in the menu bar. Settings holds the connection, providers,
// appearance and platform options. The Xcode target MeterkatMac builds it
// from Mac/ and Shared/.

import AppKit
import SwiftUI

/// Handles the `--render-icon`, `--render-panel`, `--render-window`, `--render-graphs`, `--render-setup`,
/// `--render-settings`, `--render-about` and `--render-machines` preview modes (see RenderPreviews.swift)
/// before starting the app.
/// `--background` (the login item) starts without opening the window.
@main
@MainActor
enum Launcher {
    static func main() {
        Prefs.register()
        Brand.registerFonts()
        let arguments = CommandLine.arguments
        func value(after flag: String) -> String? {
            arguments.firstIndex(of: flag).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        }
        let scale = CGFloat(value(after: "--scale").flatMap(Double.init) ?? 2)
        if let path = value(after: "--render-icon") {
            IconPreview.run(path: path, scale: scale, allProviders: arguments.contains("--all-providers"))
        }
        let dark = arguments.contains("--dark")
        let demo = arguments.contains("--demo")
        if let path = value(after: "--render-panel") {
            PanelPreview.run(path: path, scale: scale, dark: dark, demo: demo, expand: value(after: "--expand"))
        }
        if let path = value(after: "--render-window") {
            PanelPreview.run(path: path, scale: scale, dark: dark, demo: demo, expand: value(after: "--expand"),
                             window: true, section: value(after: "--section"), costs: value(after: "--costs"),
                             height: value(after: "--height").flatMap(Double.init).map { CGFloat($0) },
                             machine: value(after: "--machine"), device: value(after: "--device"),
                             sheet: value(after: "--sheet"))
        }
        if let path = value(after: "--render-settings") {
            SettingsPreview.run(path: path, tab: value(after: "--tab"), provider: value(after: "--provider"),
                                account: value(after: "--account"), size: value(after: "--size"), scale: scale,
                                dark: dark, demo: demo)
        }
        if let path = value(after: "--render-about") {
            AboutPreview.run(path: path, scale: scale, dark: dark)
        }
        if let path = value(after: "--render-graphs") {
            GraphGalleryPreview.run(path: path, scale: scale, dark: arguments.contains("--dark"))
        }
        if let path = value(after: "--render-setup") {
            SetupPreview.run(path: path, step: value(after: path) ?? "welcome", scale: scale, dark: dark)
        }
        if let path = value(after: "--render-updates") {
            UpdatesPreview.run(path: path, state: value(after: "--state") ?? "available", scale: scale,
                               dark: arguments.contains("--dark"))
        }
        if let path = value(after: "--render-machines") {
            MachinesPreview.run(path: path, machine: value(after: "--machine"), device: value(after: "--device"),
                                scale: scale, dark: dark, demo: demo,
                                height: value(after: "--height").flatMap(Double.init).map { CGFloat($0) } ?? 760)
        }
        AppDelegate.launchedInBackground = arguments.contains("--background")
        MeterkatMacApp.main()
    }
}

struct MeterkatMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model: CompanionModel
    @StateObject private var machines = MachinesModel()
    /// Sparkle and the background helper step (Mac/Updates/). Never created
    /// by the --render-* previews, which exit before the app starts.
    @StateObject private var updates: UpdateController
    @Environment(\.openWindow) private var openWindow
    @AppStorage(Prefs.showInMenuBar) private var showInMenuBar = true
    @AppStorage(Prefs.showInDock) private var showInDock = true
    @AppStorage(Prefs.iconStyle) private var iconStyle = IconStyle.combined
    @AppStorage(Prefs.showLogos) private var showLogos = true
    @AppStorage(Prefs.colored) private var colored = false
    @AppStorage(Prefs.barMode) private var barMode = BarMode.used
    @AppStorage(Prefs.hiddenProviders) private var hiddenProviders = ""
    @AppStorage(Prefs.theme) private var theme = AppTheme.system
    @AppStorage(Prefs.mainSection) private var section = MainSection.usage
    @AppStorage(Prefs.sidebarShown) private var sidebarShown = true
    @State private var usageDetailPresented = false

    init() {
        let model = CompanionModel()
        _model = StateObject(wrappedValue: model)
        _updates = StateObject(wrappedValue: UpdateController(model: model))
    }

    var body: some Scene {
        // Lets the app delegate open the window when the app is launched
        // again while it's running (Spotlight, Raycast, Finder, `open -a`).
        let _ = AppDelegate.registerMainWindowOpener { [openWindow] in openWindow(id: MainWindow.id) }
        Window("Meterkat", id: MainWindow.id) {
            DashboardView(usageDetailPresented: $usageDetailPresented)
                .environmentObject(model).environmentObject(machines).environmentObject(updates)
        }
        .defaultSize(width: 1100, height: 760)
        // The brand draws the whole window: the traffic lights float over the
        // sidebar, and the sidebar and header replace the stock title bar,
        // toolbar and list. The window's background drags it, as a title bar would.
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)
        // Opening the app shows the window (and setup, until it's done); a
        // login launch (`--background`) stays in the menu bar and Dock.
        .defaultLaunchBehavior(AppDelegate.launchedInBackground ? .suppressed : .presented)
        // Restoring an open window would override the login launch's .suppressed.
        .restorationBehavior(.disabled)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Meterkat") {
                    AppDelegate.present { openWindow(id: AboutWindow.id) }
                }
                Button("Check for Updates…") {
                    // Settings > Platform, where the Updates section is.
                    MainWindow.showSettings(tab: .platform) { openWindow(id: MainWindow.id) }
                    updates.checkNow()
                }
                .disabled(!updates.canCheckForUpdates)
            }
            // No Settings scene: ⌘, opens the main window's Settings page.
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    MainWindow.showSettings { openWindow(id: MainWindow.id) }
                }
                .keyboardShortcut(",")
            }
            CommandGroup(before: .toolbar) {
                Button("Refresh") { Task { await model.refresh(force: true) } }
                    .keyboardShortcut("r")
                Divider()
            }
            // The brand sidebar's sections and visibility, where a native
            // sidebar's would be.
            CommandGroup(replacing: .sidebar) {
                ForEach(Array(MainSection.allCases.enumerated()), id: \.element) { index, item in
                    Button(item.title) {
                        section = item
                        // Brings the window forward from About, or up when the
                        // app has no Dock icon and no window open.
                        AppDelegate.present { openWindow(id: MainWindow.id) }
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                }
                Divider()
                Button(sidebarShown ? "Hide Sidebar" : "Show Sidebar") { sidebarShown.toggle() }
                    .keyboardShortcut("s", modifiers: [.control, .command])
                    .disabled(usageDetailPresented)
                Divider()
            }
        }
        .onChange(of: showInDock) { AppDelegate.applyActivationPolicy() }
        .onChange(of: theme) { theme.apply() }

        Window("About Meterkat", id: AboutWindow.id) {
            // The title bar is hidden; the content starts under the traffic lights.
            AboutView()
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
                .padding(.top, MacChrome.titleBarHeight)
                .frame(width: 400, height: 600 + MacChrome.titleBarHeight)
                .background(Brand.ground)
                .ignoresSafeArea(.container, edges: .top)
                .brandContext(.macWindow)
                .macBrandChrome()
                .hiddenTitleBar()
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        // Every provider when Combined, the first one when Separate, or a
        // placeholder when there's nothing to show.
        MenuBarExtra(isInserted: mainItemInserted) {
            PanelView().environmentObject(model).environmentObject(updates)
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
        providerItem("tokenharbor")
        providerItem("antigravity")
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
        // The first provider's other accounts stay in the main item with it.
        return Set(stacks.map(\.providerID)).subtracting(stacks.prefix(1).map(\.providerID)).intersection(ProviderUsage.order)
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
            PanelView().environmentObject(model).environmentObject(updates)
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
            Image(nsImage: MenuBarIcon.gaugeGlyph())
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set from `--background` before the app starts.
    static var launchedInBackground = false
    /// Set while `present` waits for its window, so the activation changes
    /// it causes don't send the app back to the menu bar.
    @MainActor private static var isPresenting = false

    /// A Dock icon and app menu, or only the menu bar item. With "Show in
    /// Dock" off the app still takes a Dock icon while one of its windows is
    /// open, so the window can come to the front (see `present`). The
    /// toggle lives on the main window's Settings page, so turning it off
    /// keeps the icon until that window closes.
    @MainActor
    static func applyActivationPolicy() {
        NSApp.setActivationPolicy(showInDock || hasOpenWindow() ? .regular : .accessory)
    }

    /// Set from the App's body, which has SwiftUI's `openWindow`; the
    /// delegate has no other way to open a scene.
    @MainActor private static var openMainWindow: (() -> Void)?

    @MainActor
    static func registerMainWindowOpener(_ open: @escaping () -> Void) {
        openMainWindow = open
    }

    /// Launching the app while it's running (Spotlight, Raycast, Finder,
    /// `open -a`) opens the main window, as clicking a Dock icon does.
    /// Without this, a menu bar only app came forward with a Dock icon and
    /// no window.
    @MainActor
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // About alone, or a minimized main window, still opens the main one.
        let mainShowing = Self.openWindows().contains { Self.isMainWindow($0) && $0.isVisible }
        guard !mainShowing, let open = Self.openMainWindow else { return true }
        Self.present(open)
        return false
    }

    /// Handoff from an iPhone while the main window is closed.
    @MainActor
    func application(_ application: NSApplication, continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        guard HandoffInbox.shared.receive(userActivity) else { return false }
        if let open = Self.openMainWindow { Self.present(open) }
        return true
    }

    /// Opens the main window (any section, Settings included) or About from
    /// the menu bar panel or the app menu.
    ///
    /// A menu bar only app (`.accessory`) can't open a window from its panel:
    /// on macOS 27 (seen on 27.0.1) the window doesn't appear. So the app
    /// becomes a regular app first, the way menu bar apps with a "keep in
    /// Dock" option do, and goes back to the menu bar when its last window
    /// closes (`windowWillClose`), or when it's left with no window
    /// (`applicationDidResignActive`).
    @MainActor
    static func present(_ open: () -> Void) {
        dismissPanel()
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate()
        let before = Set(openWindows().map(ObjectIdentifier.init))
        isPresenting = true
        open()
        raiseNewWindow(excluding: before, tries: 10)
    }

    /// Brings the window `open` created to the front once it exists. An
    /// already open window that was asked for again is raised by SwiftUI.
    @MainActor
    private static func raiseNewWindow(excluding before: Set<ObjectIdentifier>, tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            MainActor.assumeIsolated {
                NSApp.activate()
                let windows = openWindows()
                if let window = windows.first(where: { !before.contains(ObjectIdentifier($0)) }) {
                    window.makeKeyAndOrderFront(nil)
                    isPresenting = false
                } else if tries > 1 {
                    raiseNewWindow(excluding: before, tries: tries - 1)
                } else {
                    // Asked for a window that was already open: bring it back
                    // if it was minimized.
                    windows.first(where: \.isMiniaturized)?.deminiaturize(nil)
                    isPresenting = false
                    if !NSApp.isActive { leaveDockIfNoWindow() }
                }
            }
        }
    }

    /// Closes the menu bar panel the button sits in, which would otherwise
    /// stay over the new window. It sends the panel an Escape key, the way a
    /// person would dismiss it: closing the panel window directly leaves the
    /// item thinking it's open, so the next click on it does nothing.
    /// Checked on macOS 27.0.1.
    @MainActor
    private static func dismissPanel() {
        let key = NSApp.keyWindow.flatMap { isDocument($0) ? nil : $0 }
        guard let panel = key ?? NSApp.windows.first(where: isPanel) else { return }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let escape = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
            ) else { return }
            panel.sendEvent(escape)
        }
    }

    /// An open menu bar panel: visible, no title bar, and not the status
    /// bar's own window.
    @MainActor
    private static func isPanel(_ window: NSWindow) -> Bool {
        window.isVisible && !isDocument(window) && !window.className.contains("StatusBar")
    }

    private static var showInDock: Bool {
        UserDefaults.standard.bool(forKey: Prefs.showInDock)
    }

    /// Document-style windows that are open, minimized ones included: the
    /// main window and About, not the menu bar panels. Uses `NSApp.windows`,
    /// since `orderedWindows` leaves minimized windows out.
    @MainActor
    private static func openWindows(excluding closing: NSWindow? = nil) -> [NSWindow] {
        NSApp.windows.filter {
            $0 !== closing && isDocument($0) && ($0.isVisible || $0.isMiniaturized)
        }
    }

    /// The main window and About have a title bar (hidden, but there); the menu bar panels and
    /// the status bar's windows don't. (`canBecomeMain` is false once a
    /// window is minimized, so it can't tell them apart.)
    @MainActor
    private static func isDocument(_ window: NSWindow) -> Bool {
        !(window is NSPanel) && window.styleMask.contains(.titled)
    }

    /// SwiftUI names the `Window` scene's NSWindow after its id.
    @MainActor
    private static func isMainWindow(_ window: NSWindow) -> Bool {
        window.identifier?.rawValue.hasPrefix(MainWindow.id) == true
    }

    @MainActor
    private static func hasOpenWindow() -> Bool { !openWindows().isEmpty }

    /// Back to the menu bar when "Show in Dock" is off and no window is open.
    @MainActor
    private static func leaveDockIfNoWindow(excluding closing: NSWindow? = nil) {
        guard !showInDock, !isPresenting, openWindows(excluding: closing).isEmpty,
              NSApp.activationPolicy() != .accessory else { return }
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Installed before the app had setup (by install.sh): nothing to set up.
        if Launchd.isInstalled, !UserDefaults.standard.bool(forKey: Prefs.setupDone) {
            UserDefaults.standard.set(true, forKey: Prefs.setupDone)
        }
        Launchd.LoginItem.migrateBundlePath()
        // A normal launch opens the window, which needs a regular app to come
        // forward; the login launch stays in the menu bar.
        let regular = Self.showInDock || !Self.launchedInBackground
        NSApp.setActivationPolicy(regular ? .regular : .accessory)
        AppTheme.saved.apply()
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowWillClose(_:)),
            name: NSWindow.willCloseNotification, object: nil
        )
    }

    /// The last window closing takes the Dock icon away again when "Show in
    /// Dock" is off.
    @MainActor @objc private func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, Self.isDocument(closing) else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated { Self.leaveDockIfNoWindow(excluding: closing) }
        }
    }

    /// Covers a launch or `present` that ended up with no window: the Dock
    /// icon goes once the person moves on to another app.
    @MainActor func applicationDidResignActive(_ notification: Notification) {
        Self.leaveDockIfNoWindow()
    }

    /// Closing the window leaves the app in the menu bar or the Dock.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
