import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Where the Machines section is: the list, one machine's page, or one of its devices.
/// The window header draws the title, back, rename and add for each (DashboardView).
enum MachinesRoute: Hashable {
    case list
    case machine(String)
    case device(machine: String, device: String)

    /// The page one level up.
    var parent: MachinesRoute {
        switch self {
        case .list, .machine: return .list
        case .device(let machine, _): return .machine(machine)
        }
    }
}

/// The Machines section: this Mac's companion, and the headless or remote machines you manage
/// from here. Each machine's page lists who is paired with it; each device's page revokes it.
/// The Mac's equivalent of the iPhone's Clients pages (docs/design-system.md, "Page rules").
struct MachinesSettings: View {
    @EnvironmentObject private var machines: MachinesModel
    @Binding var route: MachinesRoute

    var body: some View {
        Group {
            switch route {
            case .list:
                MachinesList { route = .machine($0) }
            case .machine(let id):
                MachineDetail(id: id, openDevice: { route = .device(machine: id, device: $0) },
                              removed: { route = .list })
            case .device(let machine, let device):
                DeviceDetail(machineID: machine, deviceID: device) { route = .machine(machine) }
            }
        }
        .task {
            while !Task.isCancelled {
                await machines.refreshAll()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }
}

/// The page column every Machines page uses.
private struct MachinesPage<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        RailScrollView {
            content
                .padding(.horizontal, 32)
                .padding(.top, 16)
                .padding(.bottom, 40)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - The list

/// One roomy row per machine: name, status and one line. Adding is the + in the window header.
private struct MachinesList: View {
    @EnvironmentObject private var machines: MachinesModel
    let open: (String) -> Void

    var body: some View {
        MachinesPage {
            VStack(alignment: .leading, spacing: 32) {
                VStack(alignment: .leading, spacing: 8) {
                    GroupHeading("This Mac")
                    MachineRow(id: MachinesModel.localID) { open(MachinesModel.localID) }
                        .arrowKeysMoveRows(isFirst: true, isLast: machines.machines.isEmpty)
                }
                VStack(alignment: .leading, spacing: 8) {
                    GroupHeading("Other machines")
                    if machines.machines.isEmpty {
                        Text("No other machines yet. Run `meterkat pair --owner` on a server or another computer, then add it with + at the top right.")
                            .brandFont(.body)
                            .foregroundStyle(Brand.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(machines.machines) { machine in
                        MachineRow(id: machine.id.uuidString) { open(machine.id.uuidString) }
                            .arrowKeysMoveRows(isFirst: false, isLast: machine.id == machines.machines.last?.id)
                    }
                }
            }
        }
    }
}

private struct MachineRow: View {
    @EnvironmentObject private var machines: MachinesModel
    let id: String
    let open: () -> Void

    var body: some View {
        let status = machines.status(for: id)
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: icon(status))
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(Brand.ink)
                    .frame(width: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(status)).brandFont(.label).foregroundStyle(Brand.ink)
                    Text(subtitle(status)).brandFont(.meta).foregroundStyle(Brand.inkSecondary)
                }
                Spacer()
                LinkBadge(link: status.link)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Brand.inkSecondary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 4)
        }
        .keyButtonStyle(RowButtonStyle())
        .accessibilityHint("Opens the machine's page")
    }

    private func title(_ status: MachinesModel.Status) -> String {
        if id == MachinesModel.localID { return status.host ?? MachinesModel.thisMacName }
        return machines.name(for: id)
    }

    private func icon(_ status: MachinesModel.Status) -> String {
        if id == MachinesModel.localID { return "laptopcomputer" }
        return status.me?.headless == true ? "server.rack" : "desktopcomputer"
    }

    private func subtitle(_ status: MachinesModel.Status) -> String {
        var parts: [String] = []
        if let system = status.me?.systemLabel { parts.append(system) }
        if let version = status.version { parts.append("Meterkat \(version)") }
        return parts.isEmpty ? (id == MachinesModel.localID ? "Meterkat on this Mac" : "Checking…") : parts.joined(separator: " · ")
    }
}

private struct LinkBadge: View {
    let link: MachinesModel.Link

    var body: some View {
        // The design system's connection status: an amber dot when live,
        // ink text and an icon for a problem, never colour alone.
        Group {
            switch link {
            case .checking:
                ProgressView().controlSize(.small)
            case .online:
                HStack(spacing: 6) {
                    Circle().fill(Brand.amber).frame(width: 8, height: 8).accessibilityHidden(true)
                    Text("Online").foregroundStyle(Brand.ink)
                }
            case .offline:
                Text("Unreachable").foregroundStyle(Brand.inkSecondary)
            case .rejected:
                Label("Access revoked", systemImage: "exclamationmark.triangle").foregroundStyle(Brand.ink)
            case .failed(let message):
                Label("Problem", systemImage: "exclamationmark.triangle").foregroundStyle(Brand.ink)
                    .help(message)
            }
        }
        .brandFont(.meta)
        .labelStyle(BrandLabelStyle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - One machine

/// A machine's page. The window header carries its name (the hero), back and the
/// rename pen. Under it: its status, muted; the paired devices at full weight; the
/// machine's facts and providers, muted; and Remove alone at the bottom.
private struct MachineDetail: View {
    @EnvironmentObject private var machines: MachinesModel
    @EnvironmentObject private var model: CompanionModel
    let id: String
    let openDevice: (String) -> Void
    let removed: () -> Void

    var body: some View {
        let status = machines.status(for: id)
        MachinesPage {
            VStack(alignment: .leading, spacing: 32) {
                HStack(spacing: 12) {
                    LinkBadge(link: status.link)
                    if let summary = summary(status) {
                        Text(summary).brandFont(.meta).foregroundStyle(Brand.inkSecondary)
                    }
                }
                DevicesList(id: id, open: openDevice)
                facts(status)
                if !status.providers.isEmpty {
                    SettingsGroup(title: "Providers") {
                        ForEach(providers(status), id: \.identityKey) { provider in
                            SettingsRow(title: provider.name, detail: provider.accountTitle, number: number(of: provider)) {
                                valueText(providerText(provider))
                            }
                        }
                    }
                }
                if let machine = machines.machine(for: id) {
                    DestructiveAction(
                        title: "Remove from this Mac",
                        confirmTitle: "Remove \(machine.name)?",
                        message: "Meterkat forgets its access. This Mac's own device stays in \(machine.name)'s list until you revoke it there. You can add the machine again with a new owner link.",
                        fullWidth: false
                    ) {
                        machines.remove(machine)
                        removed()
                    }
                    .padding(.top, 8)
                }
            }
        }
        .task { await machines.refresh(id) }
    }

    /// "macOS · companion 2.5.23"
    private func summary(_ status: MachinesModel.Status) -> String? {
        var parts: [String] = []
        if let system = status.me?.systemLabel { parts.append(system) }
        if let version = status.version { parts.append("Meterkat \(version)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func facts(_ status: MachinesModel.Status) -> some View {
        SettingsGroup(title: "Machine") {
            if let host = status.host ?? status.me?.host { valueRow("Host name", host) }
            if let system = status.me?.systemLabel { valueRow("System", system) }
            if let version = status.version { valueRow("Meterkat", version) }
            if let role = status.me?.role, id != MachinesModel.localID {
                valueRow("This Mac is", role == "owner" ? "an owner" : role)
            }
            if let machine = machines.machine(for: id) {
                SettingsRow(title: "Address") {
                    VStack(alignment: .trailing, spacing: 2) {
                        ForEach(machine.routes, id: \.baseURL) { route in
                            Text(route.baseURL)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(Brand.inkSecondary)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
        }
    }

    private func valueRow(_ title: String, _ value: String) -> some View {
        SettingsRow(title: title) { valueText(value) }
    }

    private func valueText(_ value: String) -> some View {
        Text(value)
            .brandFont(.body)
            .foregroundStyle(Brand.inkSecondary)
            .textSelection(.enabled)
    }

    /// The machine's provider accounts, each provider's together and in the order chosen in Settings.
    private func providers(_ status: MachinesModel.Status) -> [ProviderUsage] {
        SharedStore.usageSettings.displayed(UsageSnapshot(generatedAt: .now, providers: status.providers)).providers
    }

    /// The account's number on this Mac. Another machine's list can hold other accounts, which would
    /// number the same account differently, so its rows only name them.
    private func number(of provider: ProviderUsage) -> Int? {
        guard id == MachinesModel.localID else { return nil }
        return model.provider(key: provider.identityKey)?.accountNumber
    }

    private func providerText(_ provider: ProviderUsage) -> String {
        guard provider.isOK else { return provider.status.replacingOccurrences(of: "_", with: " ") }
        let windows = provider.windows.prefix(3).map { "\($0.label) \(UsageFormat.percent($0.effectivePercent()))" }
        return windows.joined(separator: " · ")
    }
}

// MARK: - Devices

/// The devices paired with a machine: one row each, which opens the device's page.
private struct DevicesList: View {
    @EnvironmentObject private var machines: MachinesModel
    let id: String
    let open: (String) -> Void

    var body: some View {
        let status = machines.status(for: id)
        VStack(alignment: .leading, spacing: 32) {
            if let issue = status.devicesIssue {
                Text(issue).brandFont(.body).foregroundStyle(Brand.inkSecondary)
            } else if status.link != .online && status.devices == nil {
                Text(status.link == .checking ? "Loading…" : "The machine isn't reachable right now.")
                    .brandFont(.body).foregroundStyle(Brand.inkSecondary)
            }
            if let list = status.devices {
                VStack(alignment: .leading, spacing: 8) {
                    GroupHeading("Paired devices")
                    if list.devices.isEmpty {
                        Text("No devices have paired yet. Pair one with `meterkat pair`.")
                            .brandFont(.body).foregroundStyle(Brand.inkSecondary)
                    }
                    ForEach(list.devices) { device in
                        DeviceRow(device: device) { open(device.id) }
                            .arrowKeysMoveRows(isFirst: device.id == list.devices.first?.id,
                                               isLast: device.id == list.devices.last?.id)
                    }
                }
                if let shared = list.sharedToken {
                    VStack(alignment: .leading, spacing: 12) {
                        GroupHeading("Shared token")
                        SharedRow(shared: shared)
                        Note("Older app versions, and this Mac's widgets, use the shared token. It can't be revoked on its own. `meterkat config rotate-token` replaces it, and every client still holding it must pair again.")
                    }
                }
            }
        }
    }
}

/// Name, status ("Owner", "this device") and when it was last active. Revoke is on its page.
private struct DeviceRow: View {
    let device: DeviceEntry
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(device.name).brandFont(.label).foregroundStyle(Brand.ink)
                        if device.current { Tag(text: "this device", highlighted: true) }
                    }
                    HStack(spacing: 0) {
                        Text("\(device.role.capitalized) · ")
                            .brandFont(.meta)
                            .foregroundStyle(Brand.inkSecondary)
                        TimeText(title: "Last active", date: device.lastUsedAt, emptyText: "never")
                    }
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Brand.inkSecondary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 4)
        }
        .keyButtonStyle(RowButtonStyle())
        .accessibilityHint("Opens the device's page")
    }
}

/// One paired device: its role and times, muted, and Revoke alone at the bottom.
private struct DeviceDetail: View {
    @EnvironmentObject private var machines: MachinesModel
    let machineID: String
    let deviceID: String
    let revoked: () -> Void
    @State private var revokeError: String?

    var body: some View {
        MachinesPage {
            if let device = machines.status(for: machineID).devices?.devices.first(where: { $0.id == deviceID }) {
                VStack(alignment: .leading, spacing: 32) {
                    HStack(spacing: 6) {
                        Text(device.isOwner ? "Owner: it can manage this machine's devices." : "\(device.role.capitalized): it reads usage.")
                            .brandFont(.body)
                            .foregroundStyle(Brand.inkSecondary)
                        if device.current { Tag(text: "this device", highlighted: true) }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        SettingsRow(title: "Authorized") {
                            TimeText(title: "", date: device.createdAt, emptyText: "unknown", role: .body)
                        }
                        SettingsRow(title: "Last active") {
                            TimeText(title: "", date: device.lastUsedAt, emptyText: "never", role: .body)
                        }
                        Note("Authorized is when the pairing code was used. Last active can lag by about a minute.")
                    }
                    DestructiveAction(
                        title: "Revoke \(device.name)",
                        confirmTitle: "Revoke \(device.name)?",
                        message: warning(for: device),
                        fullWidth: false
                    ) {
                        revoke(device)
                    }
                    .padding(.top, 8)
                }
            } else {
                Text("This device isn't paired with \(machines.name(for: machineID)) any more.")
                    .brandFont(.body)
                    .foregroundStyle(Brand.inkSecondary)
            }
        }
        .alert("Couldn't revoke", isPresented: Binding(get: { revokeError != nil }, set: { if !$0 { revokeError = nil } })) {
            Button("OK", role: .cancel) { revokeError = nil }
        } message: {
            Text(revokeError ?? "")
        }
    }

    private func warning(for device: DeviceEntry) -> String {
        var text = "It stops working at once and has to pair again to come back."
        if device.current {
            text = "This is the device this Mac uses to manage \(machines.name(for: machineID)). " +
                "Revoking it ends that access, and you would need a new owner link to add the machine again. " + text
        } else if device.isOwner {
            text = "It is an owner: it can manage this machine's devices. " + text
        }
        return text
    }

    private func revoke(_ device: DeviceEntry) {
        Task {
            do {
                try await machines.revoke(device, on: machineID)
                revoked()
            } catch {
                revokeError = error.localizedDescription
            }
        }
    }
}

private struct SharedRow: View {
    let shared: SharedTokenEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(shared.label).brandFont(.label).foregroundStyle(Brand.ink)
                if shared.current { Tag(text: "this device", highlighted: true) }
            }
            TimeText(title: "Last active", date: shared.lastUsedAt, emptyText: "never")
        }
    }
}

/// A wrapped explanation under a group of rows. (A List section's footer truncates to one line.)
private struct Note: View {
    let text: LocalizedStringKey

    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Text(text)
            .brandFont(.meta)
            .foregroundStyle(Brand.inkSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A `section` heading over a group of rows.
private struct GroupHeading: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .brandFont(.section)
            .foregroundStyle(Brand.ink)
            .accessibilityAddTraits(.isHeader)
            .railSection(text)
    }
}

/// A small fact next to a name: a wash chip with ink text, or amber with
/// ink text for the one that matters ("this device").
private struct Tag: View {
    let text: String
    var highlighted = false

    var body: some View {
        Text(text)
            .brandFont(.meta)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(highlighted ? Brand.amber : MacChrome.wash,
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .foregroundStyle(highlighted ? Brand.onAmber : Brand.ink)
    }
}

/// A whole row that opens something: a wash on hover and press.
private struct RowButtonStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: MacChrome.corner, style: .continuous)
        configuration.label
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .background {
                if configuration.isPressed {
                    shape.fill(MacChrome.washStrong)
                } else if hovering {
                    shape.fill(MacChrome.wash)
                }
            }
            .padding(.horizontal, -8)
            .contentShape(shape)
            .onHover { hovering = $0 }
    }
}

/// "Authorized 3 days ago", with the exact time on hover.
private struct TimeText: View {
    let title: String
    let date: Date?
    let emptyText: String
    var role: BrandRole = .meta

    var body: some View {
        Text(title.isEmpty ? capitalized(relative) : "\(title) \(relative)")
            .brandFont(role)
            .foregroundStyle(Brand.inkSecondary)
            .help(date.map { Self.exact.string(from: $0) } ?? "")
    }

    private func capitalized(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    private var relative: String {
        guard let date else { return emptyText }
        if abs(date.timeIntervalSinceNow) < 60 { return "just now" }
        return Self.relativeFormatter.localizedString(for: date, relativeTo: .now)
    }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter
    }()

    private static let exact: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        return formatter
    }()
}

// MARK: - Adding a machine

/// A flow: the one filled Add sits bottom-trailing, Cancel and the helpers are plain text.
struct AddMachineSheet: View {
    @EnvironmentObject private var machines: MachinesModel
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add a machine")
                .brandFont(.title)
                .foregroundStyle(Brand.ink)
                .accessibilityAddTraits(.isHeader)
            Text("On the machine, run `meterkat pair --owner`. Paste the link it prints, or choose a screenshot of its QR code. The link works once and expires after five minutes.")
                .brandFont(.body)
                .foregroundStyle(Brand.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                BrandFieldLabel("Pairing link")
                BrandFieldBox(multiline: true) {
                    TextField("meterkat://pair?…", text: $link, axis: .vertical)
                        .lineLimit(2...4)
                        .tint(Brand.ink)
                }
            }
            HStack(spacing: 20) {
                Button("Paste", systemImage: "doc.on.clipboard") {
                    if let text = NSPasteboard.general.string(forType: .string) { link = text }
                }
                Button("Choose QR image…", systemImage: "qrcode") { chooseImage() }
                Spacer()
            }
            .keyButtonStyle(PlainActionStyle())
            .labelStyle(BrandLabelStyle())
            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .brandFont(.body)
                    .foregroundStyle(Brand.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 20) {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyButtonStyle(PlainActionStyle())
                    .keyboardShortcut(.cancelAction)
                Button(machines.isAdding ? "Adding…" : "Add Machine") { add() }
                    .keyButtonStyle(InkButtonStyle(), ring: 26)
                    .keyboardShortcut(.defaultAction)
                    .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty || machines.isAdding)
            }
            .padding(.top, 8)
        }
        .padding(24)
        .frame(width: 440)
        .background(Brand.ground)
    }

    private func add() {
        error = nil
        Task {
            do {
                try await machines.add(link: link)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let text = QRImageReader.text(in: url) {
            link = text
            error = nil
        } else {
            error = "No QR code found in that image."
        }
    }
}

// MARK: - Renaming a machine

/// The pen beside a machine's name opens this: the name, then Save bottom-trailing.
struct RenameMachineSheet: View {
    @EnvironmentObject private var machines: MachinesModel
    @Environment(\.dismiss) private var dismiss
    let machine: MachinesModel.Machine
    @State private var name: String

    init(machine: MachinesModel.Machine) {
        self.machine = machine
        _name = State(initialValue: machine.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Rename \(machine.name)")
                .brandFont(.title)
                .foregroundStyle(Brand.ink)
                .lineLimit(2)
                .accessibilityAddTraits(.isHeader)
            Text("The name is only used on this Mac. The machine's own device list doesn't change.")
                .brandFont(.body)
                .foregroundStyle(Brand.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                BrandFieldLabel("Name")
                TextField("Name", text: $name)
                    .textFieldStyle(BrandFieldStyle())
                    .tint(Brand.ink)
                    .onSubmit(save)
            }
            HStack(spacing: 20) {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyButtonStyle(PlainActionStyle())
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyButtonStyle(InkButtonStyle(), ring: 26)
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmed.isEmpty)
            }
            .padding(.top, 8)
        }
        .padding(24)
        .frame(width: 400)
        .background(Brand.ground)
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        guard !trimmed.isEmpty else { return }
        machines.rename(machine, to: trimmed)
        dismiss()
    }
}
