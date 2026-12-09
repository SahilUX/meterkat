import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings > Machines: this Mac's companion, and the headless or remote machines you manage
/// from here. Each machine's Devices tab lists who is paired with it and lets you revoke them.
struct MachinesSettings: View {
    @EnvironmentObject private var machines: MachinesModel
    @State private var selected: String?
    @State private var showAdd = false

    init(selected: String? = nil) {
        _selected = State(initialValue: selected)
    }

    var body: some View {
        Group {
            if let selected {
                MachineDetail(id: selected) { self.selected = nil }
            } else {
                list
            }
        }
        .task {
            while !Task.isCancelled {
                await machines.refreshAll()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                VStack(alignment: .leading, spacing: 8) {
                    GroupHeading("This Mac")
                    MachineRow(id: MachinesModel.localID) { selected = MachinesModel.localID }
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        GroupHeading("Other machines")
                        Spacer()
                        Button("Add machine…", systemImage: "plus") { showAdd = true }
                    }
                    if machines.machines.isEmpty {
                        Text("No other machines yet. Run `meterkat pair --owner` on a server or another computer, then add it here with the link it prints.")
                            .brandFont(.body)
                            .foregroundStyle(Brand.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(machines.machines) { machine in
                        MachineRow(id: machine.id.uuidString) { selected = machine.id.uuidString }
                    }
                }
            }
            .padding(.horizontal, 32)
            .padding(.top, 16)
            .padding(.bottom, 40)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(isPresented: $showAdd) {
            AddMachineSheet().brandContext(.macWindow).macBrandChrome()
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
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(status)).brandFont(.label).foregroundStyle(Brand.ink)
                    Text(subtitle(status)).brandFont(.meta).foregroundStyle(Brand.inkSecondary)
                    if let summary = providerSummary(status) {
                        Text(summary).brandFont(.meta).foregroundStyle(Brand.inkSecondary)
                    }
                }
                Spacer()
                LinkBadge(link: status.link)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Brand.inkSecondary)
            }
        }
        .buttonStyle(RowButtonStyle())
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
        if let version = status.version { parts.append("companion \(version)") }
        return parts.isEmpty ? (id == MachinesModel.localID ? "The companion on this Mac" : "Checking…") : parts.joined(separator: " · ")
    }

    private func providerSummary(_ status: MachinesModel.Status) -> String? {
        let parts = status.providers.filter(\.isOK).compactMap { provider -> String? in
            guard let window = WidgetText.headline(of: provider) else { return nil }
            return "\(provider.name) \(SafeNumber.int(window.effectivePercent().rounded()))%"
        }
        return parts.isEmpty ? nil : parts.prefix(4).joined(separator: " · ")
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

private struct MachineDetail: View {
    enum Tab: String, CaseIterable, Identifiable {
        case overview = "Overview"
        case devices = "Devices"
        var id: String { rawValue }
    }

    @EnvironmentObject private var machines: MachinesModel
    let id: String
    let back: () -> Void
    @State private var tab = Tab.devices
    @State private var confirmRemove = false

    var body: some View {
        let status = machines.status(for: id)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                Button(action: back) { Label("All machines", systemImage: "chevron.left") }
                    .buttonStyle(PlainActionStyle())
                    .labelStyle(BrandLabelStyle())
                    .keyboardShortcut("[", modifiers: .command)
                HStack(alignment: .firstTextBaseline) {
                    Text(id == MachinesModel.localID ? "This Mac" : machines.name(for: id))
                        .brandFont(.section)
                        .foregroundStyle(Brand.ink)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    LinkBadge(link: status.link)
                }
                BrandSegmented(label: "View", options: Tab.allCases.map { ($0, $0.rawValue) }, selection: $tab)
            }
            .padding(.horizontal, 32)
            .padding(.top, 8)
            .padding(.bottom, 8)
            ScrollView {
                Group {
                    switch tab {
                    case .overview: overview(status)
                    case .devices: DevicesList(id: id)
                    }
                }
                .padding(.horizontal, 32)
                .padding(.top, 16)
                .padding(.bottom, 40)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .brandContext(.macWindow)
        .task { await machines.refresh(id) }
    }

    private func overview(_ status: MachinesModel.Status) -> some View {
        VStack(alignment: .leading, spacing: 32) {
            SettingsGroup(title: "Machine") {
                SettingsRow(title: "Status") { LinkBadge(link: status.link) }
                if let host = status.host ?? status.me?.host { valueRow("Host name", host) }
                if let system = status.me?.systemLabel { valueRow("System", system) }
                if let version = status.version { valueRow("Companion", version) }
                if let role = status.me?.role, id != MachinesModel.localID {
                    valueRow("This Mac is", role == "owner" ? "an owner" : role)
                }
                if let machine = machine {
                    SettingsRow(title: "Address") {
                        VStack(alignment: .trailing, spacing: 2) {
                            ForEach(machine.routes, id: \.baseURL) { route in
                                Text(route.baseURL)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(Brand.ink)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
            }
            if !status.providers.isEmpty {
                SettingsGroup(title: "Providers") {
                    ForEach(status.providers) { provider in
                        valueRow(provider.name, providerText(provider), secondary: true)
                    }
                }
            }
            if let machine {
                SettingsGroup(title: "Remove") {
                    Button("Remove from this Mac…", role: .destructive) { confirmRemove = true }
                    Note("This Mac's own device stays in \(machine.name)'s list until you revoke it there.")
                }
                .confirmationDialog("Remove \(machine.name) from this Mac?", isPresented: $confirmRemove) {
                    Button("Remove", role: .destructive) {
                        machines.remove(machine)
                        back()
                    }
                } message: {
                    Text("Meterkat forgets its access. You can add the machine again with a new owner link.")
                }
            }
        }
    }

    private func valueRow(_ title: String, _ value: String, secondary: Bool = false) -> some View {
        SettingsRow(title: title) {
            Text(value)
                .brandFont(.body)
                .foregroundStyle(secondary ? Brand.inkSecondary : Brand.ink)
                .textSelection(.enabled)
        }
    }

    private var machine: MachinesModel.Machine? {
        UUID(uuidString: id).flatMap { uuid in machines.machines.first { $0.id == uuid } }
    }

    private func providerText(_ provider: ProviderUsage) -> String {
        guard provider.isOK else { return provider.status.replacingOccurrences(of: "_", with: " ") }
        let windows = provider.windows.prefix(3).map { "\($0.label) \(SafeNumber.int($0.effectivePercent().rounded()))%" }
        return windows.joined(separator: " · ")
    }
}

// MARK: - Devices

private struct DevicesList: View {
    @EnvironmentObject private var machines: MachinesModel
    let id: String
    @State private var pending: DeviceEntry?
    @State private var revokeError: String?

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
                VStack(alignment: .leading, spacing: 16) {
                    GroupHeading("Paired devices")
                    if list.devices.isEmpty {
                        Text("No devices have paired yet. Pair one with `meterkat pair`.")
                            .brandFont(.body).foregroundStyle(Brand.inkSecondary)
                    }
                    ForEach(list.devices) { device in
                        DeviceRow(device: device) { pending = device }
                    }
                    Note("Authorized is when the pairing code was used. Last active can lag by about a minute.")
                }
                if let shared = list.sharedToken {
                    VStack(alignment: .leading, spacing: 16) {
                        GroupHeading("Shared token")
                        SharedRow(shared: shared)
                        Note("Older app versions, and this Mac's widgets, use the shared token. It can't be revoked on its own. `meterkat config rotate-token` replaces it, and every client still holding it must pair again.")
                    }
                }
            }
        }
        .confirmationDialog(
            pending.map { "Revoke \($0.name)?" } ?? "",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            presenting: pending
        ) { device in
            Button("Revoke \(device.name)", role: .destructive) { revoke(device) }
        } message: { device in
            Text(warning(for: device))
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
            text = "This is the device this Mac uses to manage \(machines.name(for: id)). " +
                "Revoking it ends that access, and you would need a new owner link to add the machine again. " + text
        } else if device.isOwner {
            text = "It is an owner: it can manage this machine's devices. " + text
        }
        return text
    }

    private func revoke(_ device: DeviceEntry) {
        Task {
            do {
                try await machines.revoke(device, on: id)
            } catch {
                revokeError = error.localizedDescription
            }
        }
    }
}

private struct DeviceRow: View {
    let device: DeviceEntry
    let onRevoke: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(device.name).brandFont(.label).foregroundStyle(Brand.ink)
                    Tag(text: device.role)
                    if device.current { Tag(text: "this device", highlighted: true) }
                }
                HStack(spacing: 12) {
                    TimeText(title: "Authorized", date: device.createdAt, emptyText: "unknown")
                    TimeText(title: "Last active", date: device.lastUsedAt, emptyText: "never")
                }
            }
            Spacer()
            Button("Revoke", role: .destructive, action: onRevoke)
                .controlSize(.small)
        }
    }
}

private struct SharedRow: View {
    let shared: SharedTokenEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(shared.label).brandFont(.label).foregroundStyle(Brand.ink)
                Tag(text: "shared")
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

    var body: some View {
        Text("\(title) \(relative)")
            .brandFont(.meta)
            .foregroundStyle(Brand.inkSecondary)
            .help(date.map { Self.exact.string(from: $0) } ?? "")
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

private struct AddMachineSheet: View {
    @EnvironmentObject private var machines: MachinesModel
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add a machine").brandFont(.section).foregroundStyle(Brand.ink)
            Text("On the machine, run `meterkat pair --owner`. Paste the link it prints, or choose a screenshot of its QR code. The link works once and expires after five minutes.")
                .brandFont(.body)
                .foregroundStyle(Brand.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("meterkat://pair?…", text: $link, axis: .vertical)
                .lineLimit(2...4)
                .textFieldStyle(.roundedBorder)
                .tint(Brand.ink)
                .font(.callout.monospaced())
            HStack {
                Button("Paste", systemImage: "doc.on.clipboard") {
                    if let text = NSPasteboard.general.string(forType: .string) { link = text }
                }
                Button("Choose QR image…", systemImage: "qrcode") { chooseImage() }
                Spacer()
            }
            .controlSize(.small)
            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .brandFont(.body)
                    .foregroundStyle(Brand.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(machines.isAdding ? "Adding…" : "Add") { add() }
                    .buttonStyle(InkButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty || machines.isAdding)
            }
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
