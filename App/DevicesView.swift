import SwiftUI

/// The devices that can read one machine's usage, for a machine this iPhone is an owner of.
/// One row per device: name, role, last active. A tap opens the device's sheet, where
/// Revoke sits alone at the bottom and asks first, then asks for Face ID, Touch ID or the
/// passcode. This page's own one destructive action, at its bottom, removes owner access
/// from this iPhone.
struct DevicesView: View {
    let clientID: UUID

    @EnvironmentObject private var store: UsageStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = DevicesModel()
    /// The row whose sheet is open.
    @State private var selected: DeviceSelection?
    @State private var isRevoking = false
    @State private var notice: String?

    private var client: PairedClient? { store.clients.first { $0.id == clientID } }
    private var token: String? { OwnerKeychain.token(for: clientID) }
    private var machine: String { client?.name ?? "this machine" }

    private var routes: [CompanionRoute] {
        guard let client else { return [] }
        var routes = client.config.routes
        if let last = client.lastRoute, let index = routes.firstIndex(of: last) {
            routes.insert(routes.remove(at: index), at: 0)
        }
        return routes
    }

    var body: some View {
        List {
            PageHeader("Devices", subtitle: "Who can read \(machine)'s usage")
            if let error = model.error {
                BrandSection {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let notice {
                BrandSection {
                    Label(notice, systemImage: "checkmark.circle")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let list = model.list {
                let mine = list.devices.filter(isThisPhone)
                let others = list.devices.filter { !isThisPhone($0) }
                if !mine.isEmpty {
                    BrandSection("This iPhone", footer: "This iPhone has two devices here: one for managing devices, one for the dashboard, widgets and alerts.") {
                        ForEach(mine) { device in row(device) }
                    }
                }
                BrandSection(mine.isEmpty ? "Authorized devices" : "Other devices",
                             footer: "Tap a device for its details or to revoke it. Last active can be a minute behind.") {
                    ForEach(others) { device in row(device) }
                    if let shared = list.sharedToken { sharedRow(shared) }
                }
            } else if model.isLoading {
                BrandSection { HStack { Spacer(); ProgressView(); Spacer() } }
            }
        }
        .brandList(minRowHeight: 72)
        .pinnedDestructiveAction(token == nil ? nil : DestructiveAction(
            title: "Remove owner access",
            confirmTitle: "Remove owner access to \(machine)?",
            message: "Only forgets it on this iPhone. Usage keeps coming in, and this iPhone stays in \(machine)'s device list until you revoke it."
        ) {
            store.forgetOwnerAccess(clientID)
            dismiss()
        })
        .brandHeaderPage("Devices")
        .refreshable { await load() }
        .task { await load() }
        .sheet(item: $selected) { selection in
            DeviceSheet(selection: selection, isRevoking: isRevoking) { device in
                selected = nil
                Task { await revoke(device) }
            }
        }
    }

    // MARK: Rows

    private func isUsageDevice(_ device: DeviceEntry) -> Bool { device.id == client?.usageDeviceID }
    private func isThisPhone(_ device: DeviceEntry) -> Bool { device.current || isUsageDevice(device) }

    /// Name, role, last active. Nothing else: the rest is on the device's sheet.
    private func row(_ device: DeviceEntry) -> some View {
        Button {
            selected = .device(device, warning: warning(for: device), purpose: purpose(of: device))
        } label: {
            DeviceRowLabel(
                name: device.name,
                status: ([device.role.capitalized] + (device.current ? ["This device"] : [])).joined(separator: " · "),
                detail: "Last active \(DeviceTime.relative(device.lastUsedAt))"
            )
        }
        .disabled(isRevoking)
    }

    private func sharedRow(_ shared: SharedTokenEntry) -> some View {
        Button {
            selected = .shared(shared)
        } label: {
            DeviceRowLabel(
                name: shared.label,
                status: (["Shared"] + (shared.current ? ["This device"] : [])).joined(separator: " · "),
                detail: "Last active \(DeviceTime.relative(shared.lastUsedAt))"
            )
        }
    }

    // MARK: Actions

    /// Which of this iPhone's two devices it is, if either.
    private func purpose(of device: DeviceEntry) -> String? {
        if device.current { return "This iPhone: owner access, for managing devices" }
        if isUsageDevice(device) { return "This iPhone: usage for the dashboard, widgets and alerts" }
        return nil
    }

    private func warning(for device: DeviceEntry) -> String {
        if device.current {
            return "This is this iPhone. You'll lose owner access to \(machine) and won't be able to manage its devices from here until you pair as an owner again. Dashboard, widgets and alerts keep working."
        }
        if isUsageDevice(device) {
            return "This is the access this iPhone uses for \(machine)'s usage. The dashboard, widgets and alerts for it stop until you pair \(machine) again."
        }
        return "\(device.name) loses access to \(machine) at once and has to pair again."
    }

    private func load() async {
        guard let token else {
            model.error = "Owner access for this machine isn't on this iPhone any more. Pair it again as an owner."
            return
        }
        await model.load(routes: routes, token: token)
        if model.lostAccess { store.forgetOwnerAccess(clientID); dismiss() }
        #if DEBUG
        await runDebugRevoke()
        #endif
    }

    #if DEBUG
    private static var debugRevokeDone = false

    /// `-MeterkatDebugRevoke NAME` opens that device's sheet, and adding
    /// `-MeterkatDebugConfirm YES` revokes it, so a simulator run can exercise the call.
    private func runDebugRevoke() async {
        guard !Self.debugRevokeDone, let name = UserDefaults.standard.string(forKey: "MeterkatDebugRevoke"),
              let device = model.list?.devices.first(where: { $0.name == name }) else { return }
        Self.debugRevokeDone = true
        if UserDefaults.standard.bool(forKey: "MeterkatDebugConfirm") {
            await revoke(device)
        } else {
            selected = .device(device, warning: warning(for: device), purpose: purpose(of: device))
        }
    }
    #endif

    private func revoke(_ device: DeviceEntry) async {
        guard let token else { return }
        // Read with the token: a pairing that finishes during the Face ID prompt changes both.
        let routes = routes
        notice = nil
        isRevoking = true
        defer { isRevoking = false }
        do {
            try await BiometricGate.confirm(reason: "Revoke \(device.name) from \(machine)")
        } catch let error as BiometricGate.BiometricError {
            if let message = error.errorDescription { model.error = message }
            return
        } catch { return }
        do {
            try await OwnerAPI.revoke(device.id, routes: routes, token: token)
            notice = "\(device.name) was revoked."
            if device.current {
                store.forgetOwnerAccess(clientID)
                dismiss()
                return
            }
            if isUsageDevice(device) { await store.refresh() }
        } catch OwnerError.notFound {
            notice = "\(device.name) was already gone."
        } catch {
            model.error = error.localizedDescription
            Haptics.play(.error)
            return
        }
        await load()
    }
}

/// A device row: name, status, one line.
private struct DeviceRowLabel: View {
    let name: String
    let status: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name)
                .brandFont(.label)
                .foregroundStyle(Brand.ink)
            MetaText("\(status) · \(detail)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The row whose sheet is open: a device, or the older shared token.
enum DeviceSelection: Identifiable {
    case device(DeviceEntry, warning: String, purpose: String?)
    case shared(SharedTokenEntry)

    var id: String {
        switch self {
        case .device(let device, _, _): return device.id
        case .shared: return "shared"
        }
    }
}

/// One device: its name as the title, exact times, and Revoke alone at the bottom.
private struct DeviceSheet: View {
    let selection: DeviceSelection
    let isRevoking: Bool
    let onRevoke: (DeviceEntry) -> Void

    var body: some View {
        NavigationStack {
            List {
                switch selection {
                case .device(let device, let warning, let purpose):
                    PageHeader(device.name, subtitle: ([device.role.capitalized] + (device.current ? ["This device"] : [])).joined(separator: " · "))
                    BrandSection("Details") {
                        if let purpose { MetaText(purpose) }
                        SettingsValueRow("Authorized") { Text(DeviceTime.exact(device.createdAt)) }
                        SettingsValueRow("Last active") { Text(DeviceTime.exact(device.lastUsedAt)) }
                    }
                    .brandFont(.meta)
                    DestructiveRow(action: DestructiveAction(
                        title: "Revoke device",
                        confirmTitle: "Revoke \(device.name)?",
                        message: warning
                    ) {
                        onRevoke(device)
                    })
                    .disabled(isRevoking)
                case .shared(let shared):
                    PageHeader(shared.label, subtitle: (["Shared"] + (shared.current ? ["This device"] : [])).joined(separator: " · "))
                    BrandSection("Details", footer: "The older shared token can't be revoked here. Run meterkat config rotate-token on the machine to retire it.") {
                        SettingsValueRow("Last active") { Text(DeviceTime.exact(shared.lastUsedAt)) }
                    }
                    .brandFont(.meta)
                }
            }
            .brandList()
            .brandHeaderPage("Device")
            .toolbar { PhoneDismissToolbar() }
        }
        .presentationDetents([.medium, .large])
        .brandSheet()
    }
}

/// Explains how to get owner access for a machine paired as a viewer, and takes the owner link.
struct OwnerAccessSheet: View {
    let clientID: UUID

    @EnvironmentObject private var store: UsageStore
    @Environment(\.dismiss) private var dismiss
    @State private var showScanner = false
    @State private var isWorking = false
    @State private var isOnScreen = false
    @State private var change: String?
    @State private var message: String?
    /// An owner link for this machine by name, at an address that isn't saved for it.
    @State private var unknownAddressLink: CompanionConfig?
    @State private var scannedLink: CompanionConfig?

    private var client: PairedClient? { store.clients.first { $0.id == clientID } }

    var body: some View {
        NavigationStack {
            List {
                PageHeader("Get owner access", subtitle: "Needs Meterkat 2.5.0 or newer on the machine.")
                BrandSection {
                    Text("Owner access lets this iPhone see which devices can read \(client?.name ?? "this machine") and revoke them, for example when one is lost. It never creates new owners: that stays on the machine.")
                    Text("On \(client?.name ?? "the machine"), run:")
                    Text(verbatim: "meterkat pair --owner")
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                    Text("Then scan the QR code it shows, or copy the meterkat:// link and paste it here. The link works once and expires after five minutes.")
                }
                if isWorking || message != nil {
                    BrandSection {
                        if isWorking { HStack { ProgressView(); Text("Pairing…").foregroundStyle(Brand.inkSecondary) } }
                        if let message {
                            Label(message, systemImage: "exclamationmark.octagon")
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .brandList()
            .brandHeaderPage("Get owner access")
            .toolbar {
                PhoneDismissToolbar()
            }
            .pinnedPrimaryAction("Scan QR code", isEnabled: !isWorking, action: { showScanner = true }) {
                Button("Paste owner link", action: paste)
                    .buttonStyle(PlainActionStyle())
                    .disabled(isWorking)
            }
            // Read the link once the scanner has closed: an alert can't open over a closing sheet.
            .sheet(isPresented: $showScanner, onDismiss: {
                guard let link = scannedLink else { return }
                scannedLink = nil
                redeem(link)
            }) {
                QRScannerSheet { scannedLink = $0 }
            }
            .alert(
                "Use a new address?",
                isPresented: Binding(get: { unknownAddressLink != nil }, set: { if !$0 { unknownAddressLink = nil } }),
                presenting: unknownAddressLink,
                actions: { link in
                    Button("Continue") { pair(link) }
                    Button("Cancel", role: .cancel) {}
                },
                message: { link in
                    let new = link.newRoutes(comparedTo: client?.config)
                    Text("This link uses \(CompanionConfig.addressList(new)), which \(new.count == 1 ? "isn't" : "aren't") saved for \(client?.name ?? "this machine"). Continue only if you made it there with `meterkat pair --owner`.")
                }
            )
        }
        .brandSheet()
        .onAppear { isOnScreen = true }
        .onDisappear {
            isOnScreen = false
            // An alert can't open over a sheet that is still closing.
            if let change { store.pairingMessage = change }
        }
    }

    private func paste() {
        guard let raw = UIPasteboard.general.string, let config = CompanionConfig(pairingString: raw) else {
            message = "The clipboard doesn't contain a meterkat://pair link."
            return
        }
        redeem(config)
    }

    private func redeem(_ link: CompanionConfig) {
        guard link.pairingCode != nil else {
            message = "That link has no one-time code. Run `meterkat pair --owner` for a new one."
            return
        }
        let names = [client?.name, client?.snapshot?.host].compactMap { $0 }
        switch link.match(saved: client?.config, names: names) {
        case .saved:
            pair(link)
        case .newAddress:
            message = nil
            unknownAddressLink = link
        case .otherMachine:
            message = "That link is for a different machine. Run `meterkat pair --owner` on \(client?.name ?? "this machine")."
        }
    }

    private func pair(_ link: CompanionConfig) {
        message = nil
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                let change = try await store.addOwnerAccess(to: clientID, link: link)
                Haptics.play(.success)
                if isOnScreen {
                    self.change = change
                    dismiss()
                } else if let change {
                    store.pairingMessage = change
                }
            } catch {
                Haptics.play(.error)
                if isOnScreen {
                    message = error.localizedDescription
                } else {
                    store.pairingMessage = error.localizedDescription
                }
            }
        }
    }
}
