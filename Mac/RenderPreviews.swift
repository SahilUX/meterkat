import AppKit
import SwiftUI

/// `--render-icon <path.png> [--scale <n>]`: fetches once, writes a preview
/// sheet of the menu bar icon and exits. Rows: template on a light and a
/// dark menu bar, then colored on both; each row has the combined icon
/// followed by the separate per-provider icons. Uses the saved settings,
/// which can be overridden per run (e.g. `-barMode remaining`). `--all-providers` draws every
/// provider the app knows, with the first provider's bars. `--demo`, `--accounts` and
/// `--hide-account` work as in `--render-panel`.
enum IconPreview {
    @MainActor
    static func run(path: String, scale: CGFloat, allProviders: Bool = false) -> Never {
        Task { @MainActor in
            let model = await OffscreenRender.model(demo: CommandLine.arguments.contains("--demo"), now: .now)
            let defaults = UserDefaults.standard
            var stacks = model.iconStacks(mode: BarMode(rawValue: defaults.string(forKey: Prefs.barMode) ?? "") ?? .used,
                                          hidden: Prefs.ids(defaults.string(forKey: Prefs.hiddenProviders) ?? ""))
            guard !stacks.isEmpty else {
                FileHandle.standardError.write(Data("No usage to draw (companion state: \(model.state))\n".utf8))
                exit(1)
            }
            if allProviders, let first = stacks.first {
                // Every known provider with the first one's bars, to check each logo against both bars.
                stacks = ProviderID.allCases.map { IconStack(providerID: $0.rawValue, name: $0.displayName, bars: first.bars) }
            }
            let options = IconOptions(showLogos: defaults.bool(forKey: Prefs.showLogos), colored: false,
                                      dimmed: model.state != .online)
            guard let png = sheet(stacks, options: options, scale: scale) else {
                FileHandle.standardError.write(Data("Couldn't render the icon\n".utf8))
                exit(1)
            }
            do {
                try png.write(to: URL(fileURLWithPath: path))
            } catch {
                FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
                exit(1)
            }
            print(path)
            exit(0)
        }
        dispatchMain()
    }

    private static func sheet(_ stacks: [IconStack], options: IconOptions, scale: CGFloat) -> Data? {
        let padding: CGFloat = 8, itemGap: CGFloat = 10, rowHeight: CGFloat = 24
        let separate = stacks.map { [$0] }
        let variants: [(background: NSColor, ink: NSColor, scheme: ColorScheme, colored: Bool)] = [
            (NSColor(white: 0.93, alpha: 1), .black, .light, false),
            (NSColor(white: 0.16, alpha: 1), .white, .dark, false),
            (NSColor(white: 0.93, alpha: 1), .black, .light, true),
            (NSColor(white: 0.16, alpha: 1), .white, .dark, true),
        ]
        let items = [stacks] + separate
        let width = padding * 2 + items.map { MenuBarIcon.width(of: $0, options: options) }.reduce(0, +)
            + itemGap * CGFloat(separate.count) + itemGap
        let height = rowHeight * CGFloat(variants.count)
        guard let context = CGContext(data: nil, width: Int(width * scale), height: Int(height * scale),
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: 0, y: height)
        context.scaleBy(x: 1, y: -1)
        for (row, variant) in variants.enumerated() {
            let top = rowHeight * CGFloat(row)
            context.setFillColor(variant.background.cgColor)
            context.fill(CGRect(x: 0, y: top, width: width, height: rowHeight))
            var x = padding
            var rowOptions = options
            rowOptions.colored = variant.colored
            for (index, item) in items.enumerated() {
                context.saveGState()
                context.translateBy(x: x, y: top + (rowHeight - MenuBarIcon.height) / 2)
                MenuBarIcon.draw(item, options: rowOptions, ink: variant.ink, scheme: variant.scheme, in: context)
                context.restoreGState()
                // A wider gap after the combined icon sets it apart from the separate ones.
                x += MenuBarIcon.width(of: item, options: rowOptions) + (index == 0 ? itemGap * 2 : itemGap)
            }
        }
        guard let image = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
}

/// Draws a view in an offscreen window and returns it as PNG data. Unlike
/// `ImageRenderer` it draws native controls (switches, segmented pickers,
/// buttons) as they look on screen, and it works while the screen is locked.
/// With no `height`, the window takes the view's own height at `width`.
enum OffscreenRender {
    @MainActor
    static func png<Content: View>(_ view: Content, width: CGFloat, height: CGFloat? = nil, dark: Bool,
                                   scale: CGFloat, settle: Duration = .seconds(1.5)) async -> Data? {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        NSApplication.shared.appearance = appearance
        let hosting = NSHostingView(rootView: view
            .environment(\.colorScheme, dark ? .dark : .light)
            .frame(width: width)
            .frame(height: height))
        hosting.appearance = appearance
        var size = NSSize(width: width, height: height ?? max(hosting.fittingSize.height, 1))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = hosting
        hosting.frame = NSRect(origin: .zero, size: size)
        window.orderBack(nil)
        try? await Task.sleep(for: settle)  // lists, charts and statuses lay out asynchronously
        hosting.layoutSubtreeIfNeeded()
        if height == nil {
            // Heights measured through preferences arrive after the first layout.
            let fitted = NSSize(width: width, height: max(hosting.fittingSize.height, 1))
            if fitted != size {
                size = fitted
                window.setContentSize(size)
                hosting.frame = NSRect(origin: .zero, size: size)
                try? await Task.sleep(for: .milliseconds(500))
                hosting.layoutSubtreeIfNeeded()
            }
        }
        let pixels = NSSize(width: size.width * scale, height: size.height * scale)
        guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(pixels.width), pixelsHigh: Int(pixels.height),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        window.orderOut(nil)
        return rep.representation(using: .png, properties: [:])
    }

    /// Writes the PNG, prints its path and exits; exits 1 with `what` on failure.
    @MainActor
    static func finish(_ png: Data?, path: String, what: String) -> Never {
        guard let png, (try? png.write(to: URL(fileURLWithPath: path))) != nil else {
            FileHandle.standardError.write(Data("Couldn't render \(what)\n".utf8))
            exit(1)
        }
        print(path)
        exit(0)
    }

    /// Overrides a preference for this process only (the argument domain).
    static func setForThisRun(_ key: String, to value: String) {
        var arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments[key] = value
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
    }

    /// The model for a render: `DemoData`'s made-up numbers with `demo`, or
    /// one fetch from this Mac's companion.
    @MainActor
    static func model(demo: Bool, now: Date) async -> CompanionModel {
        let model = CompanionModel(polling: false)
        if demo {
            model.loadSample(now: now)
        } else {
            await model.refresh()
        }
        let arguments = CommandLine.arguments
        func number(after flag: String) -> Int? {
            arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? Int(arguments[$0 + 1]) : nil }
        }
        if demo, let count = number(after: "--accounts") { model.sampleAccounts(count) }
        if let hidden = number(after: "--hide-account") { model.previewHiding(account: hidden, of: ProviderID.openai.rawValue) }
        return model
    }
}

/// `--render-setup <path.png> <step> [--dark]`: writes one first-run setup
/// step (welcome, companion, providers, iPhone) with this Mac's detected
/// providers, then exits.
enum SetupPreview {
    @MainActor
    static func run(path: String, step: String, scale: CGFloat, dark: Bool) -> Never {
        Task { @MainActor in
            let model = CompanionModel(polling: false)
            await model.refresh()
            let providers = (try? await CompanionCLI.detect()) ?? []
            let setupStep = SetupView.Step.allCases.first { "\($0)".lowercased() == step.lowercased() } ?? .welcome
            let view = SetupView(step: setupStep, preview: (providers, .ready))
                .environmentObject(model)
            let png = await OffscreenRender.png(view, width: 1040, height: 760, dark: dark, scale: scale)
            OffscreenRender.finish(png, path: path, what: "setup")
        }
        RunLoop.main.run()
        exit(0)
    }
}

/// `--render-panel <path.png> [--demo] [--dark] [--expand <provider>/<window>] [--scale <n>]`:
/// writes the popover as it would look now, then exits. `--demo` uses made-up
/// numbers instead of this Mac's companion; `--expand` opens one window's detail.
/// `--accounts <n>` gives the demo n ChatGPT accounts, and `--hide-account <n>` leaves out the nth
/// one, for this render only. `--expand` and `--costs` open the last account.
///
/// `--render-window <path.png> [--section usage|machines|settings] [--costs <provider>] [--height <n>]
/// [--machine local|<name>] [--device <name>] [--sheet add-machine|rename-machine]`
/// does the same for the main window, sidebar and header included (only the
/// traffic lights are missing). With `--height` (e.g. 760) it draws the
/// window at that size, as it opens, instead of the whole page. With
/// `--expand` it draws that window's detail sheet, and with `--costs` the
/// provider's API costs and tokens sheet, instead of the window. `--graph`
/// is accepted and ignored: every window is a graph now. On the Machines
/// section, `--machine` opens a machine's page and `--device` one of its
/// devices; `--sheet` draws the Add a machine or Rename sheet instead of the
/// window. With `--demo` the Machines section shows three made-up machines.
enum PanelPreview {
    @MainActor
    static func run(path: String, scale: CGFloat, dark: Bool, demo: Bool, expand: String?,
                    window: Bool = false, section: String? = nil, costs: String? = nil,
                    height: CGFloat? = nil, machine: String? = nil, device: String? = nil,
                    sheet: String? = nil) -> Never {
        if let section {
            OffscreenRender.setForThisRun(Prefs.mainSection, to: section)
        }
        Task { @MainActor in
            let now = Date.now
            let model = await OffscreenRender.model(demo: demo, now: now)
            let selection = expand.flatMap { selection(for: $0, in: model) }
            let mode = BarMode(rawValue: UserDefaults.standard.string(forKey: Prefs.barMode) ?? "") ?? .used
            let machines = demo ? MachinesModel.demo(providers: model.providers, now: now) : MachinesModel()
            // A machine or device route needs their statuses; the other renders don't.
            if !demo, machine != nil { await machines.refreshAll() }
            let route = MachinesPreview.route(machine: machine, device: device, in: machines)
            let png: Data?
            if window, let sheet {
                png = await sheetPNG(sheet, route: route, machines: machines, dark: dark, scale: scale)
            } else if window, let selection {
                png = await OffscreenRender.png(
                    WindowDetailView(selection: selection, mode: mode, snapshotDate: now, scrolls: false) {}
                        .brandContext(.macWindow).environmentObject(model),
                    width: 560, dark: dark, scale: scale)
            } else if window, let costs, let provider = model.providers.last(where: { $0.id == costs }) {
                png = await OffscreenRender.png(
                    APICostSheet(providerKey: provider.identityKey) {}
                        .brandContext(.macWindow).environmentObject(model),
                    width: 560, height: 1180, dark: dark, scale: scale)
            } else if window {
                // At a fixed height the page runs off the bottom, as it would
                // under the window's scroll view.
                png = await OffscreenRender.png(
                    DashboardView(snapshotDate: now, machinesRoute: route)
                        .environmentObject(model).environmentObject(machines)
                        .environmentObject(UpdateController(preview: UpdateFlow()))
                        .frame(height: height, alignment: .top)
                        .clipped(),
                    width: 1100, height: height, dark: dark, scale: scale)
            } else {
                // `--large-text`: the largest accessibility text size, to check the 320 pt width.
                let large = CommandLine.arguments.contains("--large-text")
                png = await OffscreenRender.png(PanelView(snapshotDate: now, selection: selection)
                                                    .environmentObject(model)
                                                    .environmentObject(UpdateController(preview: UpdateFlow()))
                                                    .dynamicTypeSize(large ? .accessibility3 : .large),
                                                width: PanelView.width, dark: dark, scale: scale)
            }
            OffscreenRender.finish(png, path: path, what: "the panel")
        }
        // Not dispatchMain(): SwiftUI renders on the main thread itself,
        // which dispatchMain() parks.
        RunLoop.main.run()
        exit(0)
    }

    /// The Add a machine sheet, or the Rename sheet for the `--machine` page.
    @MainActor
    private static func sheetPNG(_ sheet: String, route: MachinesRoute, machines: MachinesModel,
                                 dark: Bool, scale: CGFloat) async -> Data? {
        switch sheet {
        case "add-machine":
            return await OffscreenRender.png(AddMachineSheet().environmentObject(machines)
                                                .brandContext(.macWindow).macBrandChrome(),
                                             width: 440, dark: dark, scale: scale)
        case "rename-machine":
            let id: String? = switch route {
            case .machine(let id), .device(let id, _): id
            case .list: machines.machines.first?.id.uuidString
            }
            guard let machine = id.flatMap(machines.machine(for:)) else {
                FileHandle.standardError.write(Data("Rename needs a machine other than this Mac (--machine <name>)\n".utf8))
                exit(1)
            }
            return await OffscreenRender.png(RenameMachineSheet(machine: machine).environmentObject(machines)
                                                .brandContext(.macWindow).macBrandChrome(),
                                             width: 400, dark: dark, scale: scale)
        default:
            FileHandle.standardError.write(Data("Unknown sheet \(sheet): use add-machine or rename-machine\n".utf8))
            exit(2)
        }
    }

    /// "claude/weekly" to the last Claude account's weekly window.
    @MainActor
    private static func selection(for expand: String, in model: CompanionModel) -> WindowSelection? {
        let parts = expand.split(separator: "/").map(String.init)
        guard parts.count == 2, let provider = model.providers.last(where: { $0.id == parts[0] }) else { return nil }
        return WindowSelection(providerKey: provider.identityKey, windowID: parts[1])
    }
}

/// `--render-settings <path.png> [--tab connection|providers|appearance|platform|help] [--provider <id>]
/// [--size min|default|wide|<w>x<h>] [--demo] [--dark]`: writes the main window on its Settings
/// page (Settings has no window of its own), sidebar and header included, at the window's minimum
/// size (820×520), its default (1100×760, the default) or wide (1600×1000), then exits. With
/// `--demo`, Providers lists made-up detection results (`DemoProviders`) instead of running the
/// companion's detection; `--provider openrouter` then shows a page with a saved key,
/// `--account list|<id>|add|add-taken` with `--provider` shows a provider with several accounts,
/// `--provider add` the plus sheet alone, and `--provider none` the empty list.
enum SettingsPreview {
    @MainActor
    static func run(path: String, tab: String?, provider: String? = nil, account: String? = nil, size: String?, scale: CGFloat, dark: Bool, demo: Bool) -> Never {
        if let account, !["list", "add", "add-taken"].contains(account) { OffscreenRender.setForThisRun("settingsAccount", to: account) }
        if let provider, provider != "add", provider != "none" {
            OffscreenRender.setForThisRun("settingsProvider", to: provider)
        }
        OffscreenRender.setForThisRun(SettingsTab.storageKey,
                                      to: (SettingsTab(rawValue: tab ?? "") ?? .connection).rawValue)
        OffscreenRender.setForThisRun(Prefs.mainSection, to: MainSection.settings.rawValue)
        let frame: CGSize
        switch size ?? "default" {
        case "min": frame = CGSize(width: 820, height: 520)
        case "wide": frame = CGSize(width: 1600, height: 1000)
        case let custom where custom.contains("x"):
            let parts = custom.split(separator: "x").compactMap { Double($0) }
            frame = parts.count == 2 ? CGSize(width: parts[0], height: parts[1]) : CGSize(width: 1100, height: 760)
        default: frame = CGSize(width: 1100, height: 760)
        }
        if demo {
            ProviderSetupModel.renderProviders = DemoProviders.detected.map {
                var detected = $0
                if provider == "none" { detected.enabled = false }
                if account != nil { detected.accounts = DemoProviders.accounts[detected.id] ?? [] }
                return detected
            }
        }
        Task { @MainActor in
            let now = Date.now
            let model = await OffscreenRender.model(demo: demo, now: now)
            let view = DashboardView(snapshotDate: now)
                .environmentObject(model)
                .environmentObject(demo ? MachinesModel.demo(providers: model.providers, now: now) : MachinesModel())
                .environmentObject(UpdateController(preview: UpdateFlow()))
            if account == "add" || account == "add-taken",
               let detected = ProviderSetupModel.renderProviders?.first(where: { $0.id == provider }) {
                let taken = account == "add-taken"
                let sheet = AddAccountSheet(setup: ProviderSetupModel(), provider: detected, name: taken ? "work" : "",
                                            folder: taken ? NSHomeDirectory() + "/Clients/acme-codex" : nil,
                                            problem: !taken ? nil : detected.addsAccounts == .key
                                                ? .name("You already have an account called work.")
                                                : .folder("No \(detected.name) sign-in in this folder. Sign in there first, then add it."))
                    .brandContext(.macWindow).macBrandChrome()
                let png = await OffscreenRender.png(sheet, width: 440, dark: dark, scale: scale)
                OffscreenRender.finish(png, path: path, what: "add an account")
            }
            if provider == "add" {
                let sheet = AddProviderSheet(setup: ProviderSetupModel(providers: ProviderSetupModel.renderProviders ?? [])) { _ in }
                    .brandContext(.macWindow).macBrandChrome()
                let png = await OffscreenRender.png(sheet, width: 440, dark: dark, scale: scale)
                OffscreenRender.finish(png, path: path, what: "add a provider")
            }
            let png = await OffscreenRender.png(view, width: frame.width, height: frame.height, dark: dark,
                                                scale: scale, settle: .seconds(3))
            OffscreenRender.finish(png, path: path, what: "settings")
        }
        RunLoop.main.run()
        exit(0)
    }
}

/// `--render-about <path.png> [--dark]`: writes the About window, then exits.
enum AboutPreview {
    @MainActor
    static func run(path: String, scale: CGFloat, dark: Bool) -> Never {
        Task { @MainActor in
            let view = AboutView()
                .padding(8)
                .background(Brand.ground)
                .brandContext(.macWindow)
            let png = await OffscreenRender.png(view, width: 400, height: 600, dark: dark, scale: scale)
            OffscreenRender.finish(png, path: path, what: "About")
        }
        RunLoop.main.run()
        exit(0)
    }
}

/// `--render-machines <path.png> [--machine local|<name>] [--device <name>] [--demo] [--height <n>]
/// [--scale <n>] [--dark]`: writes the main window on its Machines section (the list, one machine's
/// page, or one of its devices) 1100 wide and 760 high (the window's default) or `--height` high, so a
/// tall page's bottom (Remove) shows, sidebar and header included, then exits. It draws the
/// real view in an offscreen window, so it works while the screen is locked. `--demo` uses three
/// made-up machines (`MachinesModel.demo`); otherwise it reads this Mac's saved machines. Without
/// `--demo`, with `$METERKAT_OWNER_LINK` set it first adds that machine, as the Add a machine sheet
/// would, and with `$METERKAT_REVOKE_DEVICE` (a device name) it revokes that device on `--machine`
/// first, through the same call as the device page's Revoke. Both exist so the pages can be
/// exercised without clicking.
enum MachinesPreview {
    @MainActor
    static func run(path: String, machine: String?, device: String? = nil, scale: CGFloat, dark: Bool,
                    demo: Bool = false, height: CGFloat = 760) -> Never {
        OffscreenRender.setForThisRun(Prefs.mainSection, to: MainSection.machines.rawValue)
        Task { @MainActor in
            let now = Date.now
            let model = await OffscreenRender.model(demo: demo, now: now)
            let machines = demo ? MachinesModel.demo(providers: model.providers, now: now) : MachinesModel()
            if !demo, let link = ProcessInfo.processInfo.environment["METERKAT_OWNER_LINK"], !link.isEmpty {
                do {
                    try await machines.add(link: link)
                } catch {
                    FileHandle.standardError.write(Data("Couldn't add the machine: \(error.localizedDescription)\n".utf8))
                    exit(1)
                }
            }
            await machines.refreshAll()
            var route = route(machine: machine, device: device, in: machines)
            if !demo, let name = ProcessInfo.processInfo.environment["METERKAT_REVOKE_DEVICE"], !name.isEmpty {
                guard case .machine(let selected) = route,
                      let entry = machines.status(for: selected).devices?.devices.first(where: { $0.name == name })
                else {
                    FileHandle.standardError.write(Data("No device named \(name) on that machine\n".utf8))
                    exit(1)
                }
                do {
                    try await machines.revoke(entry, on: selected)
                    FileHandle.standardError.write(Data("Revoked \(entry.name) (\(entry.id))\n".utf8))
                } catch {
                    FileHandle.standardError.write(Data("Revoke failed: \(error.localizedDescription)\n".utf8))
                    exit(1)
                }
                route = .machine(selected)
            }
            let view = DashboardView(snapshotDate: now, machinesRoute: route)
                .environmentObject(model)
                .environmentObject(machines)
                .environmentObject(UpdateController(preview: UpdateFlow()))
            let png = await OffscreenRender.png(view, width: 1100, height: height, dark: dark, scale: scale,
                                                settle: .seconds(2))
            OffscreenRender.finish(png, path: path, what: "the machines page")
        }
        RunLoop.main.run()
        exit(0)
    }

    /// The Machines page for `--machine` and `--device`; exits when there's no such machine or device.
    @MainActor
    static func route(machine: String?, device: String?, in machines: MachinesModel) -> MachinesRoute {
        guard let machine else { return .list }
        let id = machine == "local" ? MachinesModel.localID
            : machines.machines.first { $0.name.lowercased() == machine.lowercased() }?.id.uuidString
        guard let id else {
            FileHandle.standardError.write(Data("No machine named \(machine)\n".utf8))
            exit(1)
        }
        guard let device else { return .machine(id) }
        guard let entry = machines.status(for: id).devices?.devices.first(where: { $0.name.lowercased() == device.lowercased() })
        else {
            FileHandle.standardError.write(Data("No device named \(device) on \(machine)\n".utf8))
            exit(1)
        }
        return .device(machine: id, device: entry.id)
    }
}

extension MachinesModel {
    /// Three made-up machines for the renders: this Mac with an iPhone and an iPad paired,
    /// an online headless server where this Mac is an owner, and an unreachable Mac mini.
    /// Documentation addresses only (192.0.2.x, example.ts.net).
    static func demo(providers: [ProviderUsage], now: Date) -> MachinesModel {
        func ago(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(-seconds) }
        let server = Machine(id: UUID(uuidString: "6F1C2A0E-0000-4000-8000-000000000001")!, name: "studio-server",
                             localURL: "http://192.0.2.20:8765", remoteURL: "https://studio-server.example.ts.net",
                             deviceID: "dev-this-mac", addedAt: ago(40 * 86_400))
        let mini = Machine(id: UUID(uuidString: "6F1C2A0E-0000-4000-8000-000000000002")!, name: "Office Mac mini",
                           localURL: "http://192.0.2.31:8765", remoteURL: nil, deviceID: "dev-this-mac-2",
                           addedAt: ago(12 * 86_400))
        let local = Status(
            link: .online,
            me: MachineMe(role: "owner", kind: "local", deviceId: nil, name: nil, host: "MacBook Pro",
                          companionVersion: "2.5.23", platform: "macos", headless: false),
            devices: DeviceList(host: "MacBook Pro", companionVersion: "2.5.23", devices: [
                DeviceEntry(id: "dev-iphone", name: "iPhone 17", role: "viewer", createdAt: ago(20 * 86_400),
                            lastUsedAt: ago(180), hint: nil, current: false),
                DeviceEntry(id: "dev-ipad", name: "iPad Air", role: "viewer", createdAt: ago(9 * 86_400),
                            lastUsedAt: ago(2 * 86_400), hint: nil, current: false),
            ], sharedToken: SharedTokenEntry(label: "Shared token", lastUsedAt: ago(60), current: true), you: nil),
            providers: providers, version: "2.5.23", host: "MacBook Pro", checkedAt: now)
        let online = Status(
            link: .online,
            me: MachineMe(role: "owner", kind: "device", deviceId: "dev-this-mac", name: "MacBook Pro",
                          host: "studio-server", companionVersion: "2.5.23", platform: "linux", headless: true),
            devices: DeviceList(host: "studio-server", companionVersion: "2.5.23", devices: [
                DeviceEntry(id: "dev-this-mac", name: "MacBook Pro", role: "owner", createdAt: ago(40 * 86_400),
                            lastUsedAt: ago(30), hint: nil, current: true),
                DeviceEntry(id: "dev-pixel", name: "Pixel 9", role: "viewer", createdAt: ago(15 * 86_400),
                            lastUsedAt: ago(3_600), hint: nil, current: false),
                DeviceEntry(id: "dev-ha", name: "Home Assistant", role: "viewer", createdAt: ago(5 * 86_400),
                            lastUsedAt: ago(300), hint: nil, current: false),
            ], sharedToken: nil, you: nil),
            providers: providers.filter { ["claude", "openai"].contains($0.id) }, version: "2.5.23", host: "studio-server", checkedAt: now)
        return MachinesModel(demo: [server, mini], statuses: [
            localID: local,
            server.id.uuidString: online,
            mini.id.uuidString: Status(link: .offline, checkedAt: now),
        ])
    }
}

/// Made-up detection results for `--render-settings --demo`.
enum DemoProviders {
    static let detected: [DetectedProvider] = [
        DetectedProvider(id: "claude", name: "Claude", found: true, source: "macOS Keychain", hint: nil,
                         enabled: true, takesKey: false, savedKey: false, addsAccounts: .folder),
        DetectedProvider(id: "openai", name: "ChatGPT", found: true, source: "~/.codex/auth.json", hint: nil,
                         enabled: true, takesKey: false, savedKey: false, addsAccounts: .folder),
        DetectedProvider(id: "openrouter", name: "OpenRouter", found: false, source: nil, hint: nil,
                         enabled: true, takesKey: true, savedKey: true, addsAccounts: .key),
        DetectedProvider(id: "deepseek", name: "DeepSeek", found: false, source: nil,
                         hint: "Save an API key from platform.deepseek.com. It is only used to read your balance.",
                         enabled: false, takesKey: true, savedKey: false, addsAccounts: .key),
    ]

    /// For `--render-settings --account`.
    static let accounts: [String: [DetectedAccount]] = [
        "openai": [
            DetectedAccount(id: "first", name: "sam@example.com", source: "~/.codex", kind: .first, expired: false, hidden: false),
            DetectedAccount(id: "found", name: "studio.team@example.com", source: "~/.codex_2", kind: .found, expired: false, hidden: false),
            DetectedAccount(id: "folder", name: "~/Clients/acme-codex", source: "~/Clients/acme-codex", kind: .folder,
                            expired: true, hidden: false),
            DetectedAccount(id: "hidden", name: "old.login@example.com", source: "~/.codex-old", kind: .found, expired: false, hidden: true)
        ],
        "openrouter": [
            DetectedAccount(id: "first", name: "default", source: "config.json", kind: .first, expired: false, hidden: false),
            DetectedAccount(id: "work", name: "work", source: "config.json", kind: .key, expired: false, hidden: false)
        ]
    ]
}

/// `--render-graphs <path.png> [--dark] [--scale <n>]`: writes a sheet of the
/// usage graph's states with made-up data (header row, remaining mode, over
/// the limit, no history, reset, the full detail layout), then exits. For
/// checking the design system without a companion.
enum GraphGalleryPreview {
    @MainActor
    static func run(path: String, scale: CGFloat, dark: Bool) -> Never {
        NSApplication.shared.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let now = Date.now
        let session = UsageWindow(id: "five_hour", kind: "session", label: "5-hour", percent: 64,
                                  resetsAt: now.addingTimeInterval(2 * 3_600 + 10 * 60), windowSeconds: 18_000)
        let weekly = UsageWindow(id: "weekly", kind: "weekly", label: "Weekly", percent: 68,
                                 resetsAt: now.addingTimeInterval(3 * 86_400 + 21 * 3_600), windowSeconds: 604_800)
        let over = UsageWindow(id: "monthly", kind: "monthly", label: "Monthly", percent: 118,
                               resetsAt: now.addingTimeInterval(9 * 86_400), windowSeconds: 30 * 86_400)
        let fresh = UsageWindow(id: "weekly_fable", kind: "model", label: "Fable", percent: 3,
                                resetsAt: now.addingTimeInterval(6 * 86_400), windowSeconds: 604_800)
        let reset = UsageWindow(id: "five_hour", kind: "session", label: "5-hour", percent: 80,
                                resetsAt: now.addingTimeInterval(-60), windowSeconds: 18_000)
        func climb(_ window: UsageWindow, shape: [Double]) -> [UsageSample] {
            guard let start = window.windowStart else { return [] }
            let span = now.timeIntervalSince(start)
            return shape.indices.map { index in
                UsageSample(date: start.addingTimeInterval(span * Double(index) / Double(shape.count - 1)),
                            percent: window.percent * shape[index])
            }
        }
        let wiggle: [Double] = [0, 0.04, 0.16, 0.3, 0.33, 0.47, 0.62, 0.7, 0.86, 1]
        // ImageRenderer can't draw the AppKit view that reads the pointer.
        let gallery = VStack(alignment: .leading, spacing: 32) {
            Text("Meterkat").brandFont(.title).foregroundStyle(Brand.ink)
            UsageChartView(window: session, providerID: "claude", samples: climb(session, shape: wiggle),
                           now: now, isCompact: true, showsHeader: true, inspectable: false)
            UsageChartView(window: weekly, providerID: "claude", mode: .remaining,
                           samples: climb(weekly, shape: wiggle), now: now, isCompact: true, showsHeader: true,
                           freshness: "Cached · 12 min ago", inspectable: false)
            UsageChartView(window: over, providerID: "openai", samples: climb(over, shape: [0, 0.2, 0.5, 0.8, 0.95, 1]),
                           now: now, isCompact: true, showsHeader: true, inspectable: false)
            UsageChartView(window: fresh, providerID: "claude", samples: [], now: now, isCompact: true, showsHeader: true, inspectable: false)
            UsageChartView(window: reset, providerID: "claude", samples: [], now: now, isCompact: true, showsHeader: true, inspectable: false)
            UsageChartView(window: session, providerID: "claude", samples: climb(session, shape: wiggle), now: now,
                           inspectable: false)
        }
        .padding(16)
        .frame(width: 390)
        .background(Brand.ground)
        .brandContext(.phone)
        .environment(\.colorScheme, dark ? .dark : .light)
        let renderer = ImageRenderer(content: gallery)
        renderer.scale = scale
        var png: Data?
        NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
            png = renderer.cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
        }
        guard let png, (try? png.write(to: URL(fileURLWithPath: path))) != nil else {
            FileHandle.standardError.write(Data("Couldn't render the graphs\n".utf8))
            exit(1)
        }
        print(path)
        exit(0)
    }
}

/// `--render-updates <path.png> --state <available|progress|partial|done|done-skip|failed|helper|helper-only|idle>
/// [--dark] [--scale <n>]`: writes the popover banner next to Settings' Updates section in one state of
/// the update flow, with sample text, then exits. No Sparkle and no network: the controller is a
/// fixed preview. Drawn in an offscreen window (like `--render-machines`) so the toggle and progress
/// indicators render.
enum UpdatesPreview {
    @MainActor
    static func run(path: String, state: String, scale: CGFloat, dark: Bool) -> Never {
        NSApplication.shared.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        guard let controller = controller(for: state) else {
            FileHandle.standardError.write(Data("Unknown state \(state)\n".utf8))
            exit(2)
        }
        Task { @MainActor in
            let size = NSSize(width: 920, height: 420)
            let sheet = HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 8) {
                    caption("Popover")
                    VStack(alignment: .leading, spacing: 12) {
                        UpdateBanner()
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Meterkat").font(.headline)
                            Text("This Mac").font(.caption).foregroundStyle(.secondary)
                        }
                        Divider()
                        Text("Usage graphs").brandFont(.meta).foregroundStyle(Brand.inkSecondary)
                    }
                    .padding(14)
                    .frame(width: 320, alignment: .leading)
                    .background(Brand.ground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .brandContext(.macPopover)
                }
                VStack(alignment: .leading, spacing: 8) {
                    caption("Settings › Platform")
                    Form { UpdatesSettingsSection() }
                        .formStyle(.grouped)
                        .frame(width: 520, height: 340)
                        .scrollDisabled(true)
                }
            }
            .padding(20)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
            .environmentObject(controller)
            let hosting = NSHostingView(rootView: sheet)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled],
                                  backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = hosting
            window.orderBack(nil)
            try? await Task.sleep(for: .seconds(1))
            hosting.layoutSubtreeIfNeeded()
            guard let rep = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
            rep.size = size
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            guard let png = rep.representation(using: .png, properties: [:]),
                  (try? png.write(to: URL(fileURLWithPath: path))) != nil else {
                FileHandle.standardError.write(Data("Couldn't render the update views\n".utf8))
                exit(1)
            }
            print(path)
            exit(0)
        }
        RunLoop.main.run()
        exit(0)
    }

    private static func caption(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
    }

    /// Sample states. The What's new text is what a release's first paragraph might say.
    @MainActor
    private static func controller(for state: String) -> UpdateController? {
        let whatsNew = "Every limit is now a graph with a forecast, so you can see when you'll run out before it happens."
        let checked = Date.now.addingTimeInterval(-3 * 3_600)
        switch state {
        case "available":
            return UpdateController(preview: UpdateFlow(phase: .available(.init(whatsNew: whatsNew, includesApp: true))))
        case "helper-only":
            return UpdateController(preview: UpdateFlow(phase: .available(.init(whatsNew: nil, includesApp: false))))
        case "progress":
            return UpdateController(preview: UpdateFlow(phase: .downloading(progress: 0.42)))
        case "helper":
            return UpdateController(preview: UpdateFlow(phase: .companionUpdating, appUpdated: true))
        case "partial":
            return UpdateController(
                preview: UpdateFlow(phase: .failed(stage: .companion, message: UpdateFlow.helperFailedAfterAppMessage),
                                    appUpdated: true),
                errorDetail: CompanionCLI.Failure.runtimeMissing.localizedDescription)
        case "done":
            return UpdateController(preview: UpdateFlow(phase: .allDone, appUpdated: true, helperResult: .updated))
        case "done-skip":
            // No background helper set up on this Mac: nothing to update there.
            return UpdateController(preview: UpdateFlow(phase: .allDone, appUpdated: true, helperResult: .notApplicable))
        case "failed":
            return UpdateController(
                preview: UpdateFlow(phase: .failed(stage: .download, message: UpdateFlow.downloadFailedMessage)))
        case "idle":
            return UpdateController(preview: UpdateFlow(), lastChecked: checked)
        default:
            return nil
        }
    }
}
