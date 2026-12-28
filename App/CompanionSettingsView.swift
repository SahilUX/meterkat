import SwiftUI
import UIKit

/// Paired clients, one roomy row each: name, status, one line. "Pair a client" is the
/// plus at the top right. Every action lives on the client's own page.
struct ClientsView: View {
    @EnvironmentObject private var store: UsageStore
    /// Pushes the pairing page; the path lives in `SettingsView`.
    var onPair: () -> Void

    var body: some View {
        List {
            PageHeader("Clients", subtitle: store.clients.isEmpty ? nil : "Computers running the companion")
            if store.clients.isEmpty {
                BrandSection {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("No clients yet")
                            .brandFont(.label)
                            .foregroundStyle(Brand.ink)
                        MetaText("Pair a computer running the companion with the plus at the top.")
                    }
                    .padding(.vertical, 8)
                }
            } else {
                BrandSection(footer: "The default client supplies a provider when more than one client reports the same account. Another client takes over if it is unavailable. Accounts with different names appear separately.") {
                    ForEach(Array(store.clients.enumerated()), id: \.element.id) { index, client in
                        NavigationLink(value: SettingsPage.client(client.id)) {
                            ClientRow(client: client, isDefault: index == 0,
                                      error: store.clientErrors[client.id])
                        }
                    }
                }
            }
        }
        .brandList(minRowHeight: 72)
        .brandHeaderPage("Clients")
        .toolbar {
            PhoneAddToolbar(accessibilityLabel: "Pair a client", action: onPair)
        }
        .task { await store.refreshMachineInfo() }
        .refreshable {
            await store.refresh()
            await store.refreshMachineInfo()
        }
    }
}

/// One client in the list: name and "Default" over one meta line, "Reachable · Updated 3 min ago".
private struct ClientRow: View {
    let client: PairedClient
    let isDefault: Bool
    let error: String?

    var body: some View {
        let reachability = Reachability(client: client, error: error)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(client.name)
                    .brandFont(.label)
                    .foregroundStyle(Brand.ink)
                Spacer(minLength: 8)
                if isDefault {
                    Text("Default")
                        .brandFont(.meta)
                        .foregroundStyle(Brand.inkSecondary)
                }
            }
            ClientStatusLine(client: client, reachability: reachability)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

/// "Reachable · Updated 3 min ago" with the reachability mark, in meta.
private struct ClientStatusLine: View {
    let client: PairedClient
    let reachability: Reachability

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            reachability.mark
            TimelineView(.periodic(from: .now, by: 60)) { context in
                Text(text(now: context.date))
                    .brandFont(.meta)
                    .foregroundStyle(Brand.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(Brand.inkSecondary)
    }

    private func text(now: Date) -> String {
        guard let updated = client.snapshot?.generatedAt else { return reachability.label }
        return "\(reachability.label) · Updated \(Freshness.age(since: updated, now: now))"
    }
}

/// One client's page. The name is the title, with a pen beside it to rename. Neutral
/// actions are plain text, the details are muted and lower down, and "Remove client"
/// sits alone at the bottom, red, and asks first.
struct ClientPageView: View {
    let clientID: UUID

    @EnvironmentObject private var store: UsageStore
    @Environment(\.dismiss) private var dismiss
    @State private var renaming = false
    @State private var showOwnerAccess = false
    @State private var isTesting = false
    @State private var routeChecks: [RouteCheck] = []

    private var client: PairedClient? { store.clients.first { $0.id == clientID } }
    private var isDefault: Bool { store.clients.first?.id == clientID }
    private var machineInfo: MachineMe? { store.machineInfo[clientID] }

    var body: some View {
        List {
            if let client {
                header(client)
                actionsSection(client)
                if !routeChecks.isEmpty {
                    BrandSection("Connection test") {
                        ForEach(routeChecks) { check in RouteCheckRow(check: check) }
                    }
                }
                detailsSection(client)
            } else {
                BrandSection {
                    MetaText("This client isn't paired any more.")
                }
            }
        }
        .brandList()
        .pinnedDestructiveAction(client.map { client in
            DestructiveAction(
                title: "Remove client",
                confirmTitle: "Remove \(client.name)?",
                message: "Removes this client's address and token from this iPhone. Its usage leaves the app, widgets and alerts."
            ) {
                store.removeClient(clientID)
                dismiss()
            }
        })
        // The name is the page header's title; the bar just says what kind of page this is.
        .brandHeaderPage("Client")
        .sheet(isPresented: $renaming) {
            ClientRenameSheet(clientID: clientID).environmentObject(store)
        }
        .sheet(isPresented: $showOwnerAccess) {
            OwnerAccessSheet(clientID: clientID).environmentObject(store)
        }
        .task { await store.refreshMachineInfo() }
        .refreshable {
            await store.refresh()
            await store.refreshMachineInfo()
        }
        #if DEBUG
        .onAppear {
            if DebugLaunch.screen == "settings.client.rename" { renaming = true }
            if DebugLaunch.screen == "settings.owner" { showOwnerAccess = true }
        }
        #endif
    }

    // MARK: Sections

    /// The name at title size with the rename pen, then the status line.
    private func header(_ client: PairedClient) -> some View {
        let reachability = Reachability(client: client, error: store.clientErrors[clientID])
        return VStack(alignment: .leading, spacing: 6) {
            PageHeader(client.name) {
                EditIconButton(accessibilityLabel: "Rename \(client.name)") { renaming = true }
            }
            ClientStatusLine(client: client, reachability: reachability)
            if isDefault {
                MetaText("Default client")
            }
        }
        .listRowSeparator(.hidden)
        .brandRows()
    }

    /// Neutral actions, plain text: make default, test, edit the connection, devices.
    private func actionsSection(_ client: PairedClient) -> some View {
        let isOwner = client.ownerDeviceID != nil && OwnerKeychain.token(for: clientID) != nil
        return BrandSection(footer: isOwner
                            ? "This iPhone is an owner of this machine: it can list and revoke the devices that read its usage."
                            : "Paired as a viewer: this iPhone reads usage but can't see or revoke devices. Run `meterkat pair --owner` on the machine to get owner access.") {
            if isOwner {
                NavigationLink(value: SettingsPage.devices(clientID)) {
                    Text("Devices")
                }
            } else {
                Button("Get owner access") { showOwnerAccess = true }
            }
            NavigationLink(value: SettingsPage.clientConnection(clientID)) {
                Text("Edit connection")
            }
            Button {
                Task { await testConnection(client) }
            } label: {
                HStack {
                    Text("Test connection")
                    Spacer()
                    if isTesting { ProgressView() }
                }
            }
            .disabled(isTesting)
            if !isDefault {
                Button("Make default") { store.makeDefault(clientID) }
            }
        }
    }

    /// Secondary facts in muted values: route, computer, system, version, access.
    private func detailsSection(_ client: PairedClient) -> some View {
        BrandSection("Details") {
            if let route = client.lastRoute {
                SettingsValueRow("Using") {
                    Label(route.kind.label, systemImage: route.kind.systemImage)
                        .labelStyle(.titleAndIcon)
                }
            }
            if let host = client.snapshot?.host {
                SettingsValueRow("Computer") { Text(host) }
            }
            if let system = machineInfo?.systemLabel {
                SettingsValueRow("System") { Text(system) }
            }
            if let version = machineInfo?.companionVersion ?? client.snapshot?.companionVersion {
                SettingsValueRow("Companion version") { Text(version) }
            }
            SettingsValueRow("Access") { Text(client.ownerDeviceID != nil ? "Owner" : "Viewer") }
            if let error = store.clientErrors[clientID] {
                Label(error, systemImage: "exclamationmark.triangle")
                    .brandFont(.meta)
                    .foregroundStyle(Brand.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .brandFont(.meta)
    }

    // MARK: Actions

    /// Probes each saved route on its own, then refreshes the usage.
    private func testConnection(_ client: PairedClient) async {
        isTesting = true
        defer { isTesting = false }
        let config = client.config
        routeChecks = config.routes.map { RouteCheck(route: $0) }
        await withTaskGroup(of: (CompanionRoute, RouteCheck.Status).self) { group in
            for route in config.routes {
                group.addTask {
                    switch await CompanionClient.probe(route: route, token: config.token) {
                    case .success(let snapshot):
                        return (route, .connected(snapshot.host ?? "companion"))
                    case .failure(let error):
                        return (route, .failed(error.localizedDescription))
                    }
                }
            }
            for await (route, status) in group {
                if let index = routeChecks.firstIndex(where: { $0.route == route }) {
                    routeChecks[index].status = status
                }
            }
        }
        await store.refresh()
        await store.refreshMachineInfo()
    }
}

/// Renames a client: one field and a pinned Save.
struct ClientRenameSheet: View {
    let clientID: UUID

    @EnvironmentObject private var store: UsageStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @FocusState private var focused: Bool

    private var client: PairedClient? { store.clients.first { $0.id == clientID } }
    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            List {
                PageHeader("Rename client", subtitle: client.map { "Now called \($0.name)" })
                BrandSection(footer: "Shown on this iPhone, its widgets and the watch.") {
                    VStack(alignment: .leading, spacing: 6) {
                        BrandFieldLabel("Client name")
                        TextField("Client name", text: $name)
                            .focused($focused)
                            .submitLabel(.done)
                            .onSubmit(save)
                            .textFieldStyle(BrandFieldStyle())
                    }
                }
            }
            .brandList()
            .brandHeaderPage("Rename")
            .toolbar { PhoneDismissToolbar() }
            .pinnedPrimaryAction("Save", isEnabled: !trimmed.isEmpty && trimmed != client?.name, action: save)
        }
        .presentationDetents([.medium, .large])
        .brandSheet()
        .onAppear {
            name = client?.name ?? ""
            focused = true
        }
    }

    private func save() {
        guard let client, !trimmed.isEmpty else { return }
        let newName = trimmed
        // `updateClient` renames at once, then refetches with the unchanged config.
        Task { _ = await store.updateClient(client.id, name: newName, config: client.config, fromLink: false) }
        dismiss()
    }
}

/// Whether the last refresh reached a client's companion. Words first; the
/// mark is an amber dot when reachable and an icon otherwise, never colour alone.
struct Reachability {
    enum State { case reachable, checking, unreachable, rejected }

    let label: String
    let state: State

    init(client: PairedClient, error: String?) {
        if let error {
            let rejected = CompanionError.isRejection(error)
            label = rejected ? "Token rejected" : "Unreachable"
            state = rejected ? .rejected : .unreachable
        } else if client.snapshot != nil {
            label = "Reachable"
            state = .reachable
        } else {
            label = "Checking"
            state = .checking
        }
    }

    @ViewBuilder
    var mark: some View {
        switch state {
        case .reachable:
            Circle().fill(Brand.amber).frame(width: 8, height: 8).accessibilityHidden(true)
        case .checking:
            Image(systemName: "ellipsis").imageScale(.small).accessibilityHidden(true)
        case .unreachable:
            Image(systemName: "bolt.horizontal.circle").imageScale(.small).accessibilityHidden(true)
        case .rejected:
            Image(systemName: "key.slash").imageScale(.small).accessibilityHidden(true)
        }
    }
}

/// Result of probing one route.
struct RouteCheck: Identifiable, Equatable {
    enum Status: Equatable {
        case testing
        case connected(String)
        case failed(String)
    }

    let route: CompanionRoute
    var status: Status = .testing
    var id: CompanionRoute.Kind { route.kind }
}

/// "Local network   ● Connected · studio-mac", or why the route failed.
struct RouteCheckRow: View {
    let check: RouteCheck

    var body: some View {
        SettingsValueRow(check.route.kind.label) {
            switch check.status {
            case .testing:
                ProgressView()
            case .connected(let host):
                HStack(spacing: 5) {
                    Circle().fill(Brand.amber).frame(width: 8, height: 8).accessibilityHidden(true)
                    Text("Connected · \(host)")
                }
            case .failed(let error):
                Label(error, systemImage: "xmark.circle")
                    .lineLimit(3)
            }
        }
    }
}

/// Two pages share this form. With no `clientID` it is the pairing flow: its one pinned
/// action scans the pairing QR code, a pasted link or typed addresses are the plain
/// alternatives. With a `clientID` it edits that client's addresses, one level below its
/// page, with a pinned "Save & Test".
struct CompanionSettingsView: View {
    @EnvironmentObject private var store: UsageStore
    @Environment(\.dismiss) private var dismiss
    var clientID: UUID? = nil
    @State private var addedClientID: UUID?

    @State private var nameText = ""
    @State private var localText = ""
    @State private var remoteText = ""
    @State private var tokenText = ""
    @State private var revealToken = false
    @State private var isTesting = false
    @State private var routeChecks: [RouteCheck] = []
    @State private var message: String?
    @State private var showScanner = false
    @State private var scannedLink: CompanionConfig?
    @FocusState private var field: Field?

    /// The text fields, in the order the keyboard's Next key follows.
    private enum Field { case name, local, remote, token }

    private var isPairing: Bool { clientID == nil }

    var body: some View {
        Group {
            if isPairing {
                form
                    .pinnedPrimaryAction("Scan QR code", isEnabled: !isTesting, isVisible: field == nil, action: { showScanner = true }) {
                        Button("Paste pairing link", action: pastePairingLink)
                            .buttonStyle(PlainActionStyle())
                            .disabled(isTesting)
                    }
            } else {
                form
                    .pinnedPrimaryAction("Save & Test", isEnabled: canSave && !isTesting, isVisible: field == nil) {
                        Task { await saveAndTest() }
                    }
            }
        }
        // Pair once the scanner has closed: the "Replace saved computer?" alert can't open over a closing sheet.
        .sheet(isPresented: $showScanner, onDismiss: {
            guard let link = scannedLink else { return }
            scannedLink = nil
            apply(link)
        }) {
            QRScannerSheet { scannedLink = $0 }
        }
        .onAppear { loadConfig() }
        // Not on every refresh, and not during a test: either would drop what was typed.
        .onChange(of: client?.config) { _, _ in if !isTesting { loadConfig() } }
        .onChange(of: client?.name) { _, name in if let name, !isTesting { nameText = name } }
    }

    private var form: some View {
        ScrollViewReader { scroll in
            List {
                if isPairing {
                    PageHeader("Pair a client", subtitle: "On a Mac, the Meterkat menu bar app shows a pairing QR code. On Linux, meterkat setup and meterkat pair show one. Scan it, or copy the meterkat:// link and paste it.")
                } else {
                    PageHeader("Connection", subtitle: client.map { "How this iPhone reaches \($0.name)" })
                }
                if message != nil || !routeChecks.isEmpty || isTesting {
                    resultSection.id("pairing-result")
                }
                if isPairing {
                    BrandSection(footer: "Optional. A pairing link names the client for you.") {
                        VStack(alignment: .leading, spacing: 6) {
                            BrandFieldLabel("Name")
                            TextField("Client name", text: $nameText)
                                .textFieldStyle(BrandFieldStyle())
                                .focused($field, equals: .name)
                                .submitLabel(.next)
                                .onSubmit { field = .local }
                        }
                    }
                }
                connectionSection
                if isPairing {
                    BrandSection("Get the companion") {
                        GetCompanion("Open this page on your computer to install it:")
                    }
                }
                if !isPairing {
                    // A rotated or revoked token: pair this same client again, keeping its name
                    // and history (saveAndTest updates it in place rather than adding a client).
                    BrandSection("Replace pairing", footer: "Use a new pairing link from the companion when this iPhone's token was revoked or replaced.") {
                        Button("Scan QR code") { showScanner = true }
                            .buttonStyle(PlainActionStyle())
                            .disabled(isTesting)
                        Button("Paste pairing link", action: pastePairingLink)
                            .buttonStyle(PlainActionStyle())
                            .disabled(isTesting)
                    }
                }
            }
            .brandList()
            .brandHeaderPage(isPairing ? "Pair a client" : "Connection")
            .onChange(of: message) { _, error in
                if error != nil { scroll.scrollTo("pairing-result", anchor: .top) }
            }
        }
    }

    private var effectiveClientID: UUID? { clientID ?? addedClientID }
    private var client: PairedClient? { store.clients.first { $0.id == effectiveClientID } }

    // MARK: Sections

    private var resultSection: some View {
        BrandSection(isPairing ? "Pairing" : "Connection test") {
            if isTesting, routeChecks.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Pairing…").foregroundStyle(Brand.inkSecondary)
                }
            }
            if let message {
                Label(message, systemImage: "exclamationmark.octagon")
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(routeChecks) { check in
                RouteCheckRow(check: check)
            }
        }
    }

    private var connectionSection: some View {
        BrandSection(isPairing ? "Enter by hand" : "Addresses", footer: isPairing
                     ? "The local address is tried first, then the remote one. Either is optional, but at least one is needed."
                     : "The saved token stays on this iPhone and is hidden here. The local address is tried first, then the remote one.") {
            urlField(
                "Local URL",
                placeholder: "http://192.168.1.20:47300",
                caption: "Used on your home network",
                text: $localText
            )
            .focused($field, equals: .local)
            .submitLabel(.next)
            .onSubmit { field = .remote }
            urlField(
                "Remote URL",
                placeholder: "http://100.x.y.z:47300",
                caption: "Tailscale or another address that works away from home",
                text: $remoteText
            )
            .focused($field, equals: .remote)
            .submitLabel(isPairing ? .next : .done)
            .onSubmit { field = isPairing ? .token : nil }
            if isPairing {
                tokenField
                    .focused($field, equals: .token)
                    .submitLabel(.done)
                Button("Connect") {
                    Task { await saveAndTest() }
                }
                .disabled(!canSave || isTesting)
            }
        }
    }

    // MARK: Rows

    private func urlField(_ title: String, placeholder: String, caption: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            BrandFieldLabel(title)
            TextField(placeholder, text: text)
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textFieldStyle(BrandFieldStyle())
            Text(caption)
                .brandFont(.meta)
                .foregroundStyle(Brand.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }

    private var tokenField: some View {
        VStack(alignment: .leading, spacing: 6) {
            BrandFieldLabel("Token")
            Group {
                if revealToken {
                    TextField("Pairing token", text: $tokenText)
                } else {
                    SecureField("Pairing token", text: $tokenText)
                }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .textFieldStyle(BrandFieldStyle(trailingInset: 36))
            .overlay(alignment: .trailing) {
                Button {
                    revealToken.toggle()
                } label: {
                    Image(systemName: revealToken ? "eye.slash" : "eye")
                        .foregroundStyle(Brand.inkSecondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .padding(.trailing, 2)
                .accessibilityLabel(revealToken ? "Hide token" : "Show token")
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: Actions

    private func loadConfig() {
        guard let client else { return }
        nameText = client.name
        localText = client.config.localURL ?? ""
        remoteText = client.config.remoteURL ?? ""
        // Typed on the pairing page: kept, so a wrong token can be corrected after a failed try.
        if !isPairing { tokenText = "" }
    }

    private var canSave: Bool {
        (client != nil || !trimmed(tokenText).isEmpty) && !(trimmed(localText).isEmpty && trimmed(remoteText).isEmpty)
    }

    /// Saves the fields, or `link` when one was scanned or pasted. The fields can be reset meanwhile, so
    /// a link's addresses and code never come from them.
    private func saveAndTest(link: CompanionConfig? = nil) async {
        field = nil
        message = nil
        routeChecks = []
        isTesting = true
        defer { isTesting = false }
        // On the pairing page a link may be for another computer than the one just added there.
        let editingID = link == nil ? effectiveClientID : clientID
        let clientName = nameText
        var config = CompanionConfig(
            localURL: link == nil ? localText : link?.localURL,
            remoteURL: link == nil ? remoteText : link?.remoteURL,
            token: PairedClient.pairingToken(link: link?.token, saved: client?.config.token, typed: trimmed(tokenText)))
        config.name = link?.name
        let redeemed = link?.pairingCode != nil
        var savedID: UUID?
        if let link, redeemed {
            do {
                switch try await store.redeemPairing(link, editing: editingID) {
                case .cancelled:
                    clearLink()
                    return
                case .ready(let paired, let owner):
                    config = paired
                    // Saved before the test: the code is spent, so this pairing can't be made again.
                    if let editingID {
                        store.updatePairing(editingID, name: clientName, config: paired, owner: owner, fromLink: true)
                        savedID = editingID
                    } else {
                        savedID = store.addPairing(paired, name: clientName, owner: owner)
                        addedClientID = savedID
                    }
                    clearLink()
                case .updated(let change):
                    store.pairingMessage = change
                    Haptics.play(.success)
                    if clientID == nil { dismiss() }
                    clearLink()
                    return
                }
            } catch {
                message = error.localizedDescription
                Haptics.play(.error)
                clearLink()
                return
            }
        }
        guard config.isComplete else {
            message = "Enter the token and at least one URL."
            if link != nil { clearLink() }
            return
        }
        routeChecks = config.routes.map { RouteCheck(route: $0) }
        let test = await ConnectionTest.run(config) { route, result in
            guard let index = routeChecks.firstIndex(where: { $0.route == route }) else { return }
            switch result {
            case .success(let snapshot): routeChecks[index].status = .connected(snapshot.host ?? "companion")
            case .failure(let error): routeChecks[index].status = .failed(error.localizedDescription)
            }
        }
        guard PairingSave.isSaved(redeemed: redeemed, test: test) else {
            message = "Meterkat couldn't reach the companion. Check the addresses and try again."
            Haptics.play(.error)
            if link != nil { clearLink() }
            return
        }
        if redeemed {
            if test.reached {
                if let savedID { message = await store.fetch(savedID) }
            } else {
                message = "Pairing saved, but the client couldn't be reached. Check the addresses and try again."
                // Not awaited: it would only wait for the same addresses again.
                if let savedID { Task { await store.fetch(savedID) } }
            }
        } else if let editingID {
            message = await store.updateClient(editingID, name: clientName, config: config, fromLink: link != nil)
        } else {
            message = await store.addClient(config, name: clientName)
            if let added = store.clients.first(where: { $0.config == config }) { addedClientID = added.id }
        }
        clearLink()
        Haptics.play(message == nil ? .success : .error)
        if clientID == nil && message == nil { dismiss() }
    }

    /// Fills the fields from a scanned or pasted pairing link, then saves and tests.
    private func apply(_ config: CompanionConfig) {
        if PairedClient.isPlaceholderName(nameText), let name = config.name { nameText = name }
        localText = config.localURL ?? ""
        remoteText = config.remoteURL ?? ""
        tokenText = config.token
        Task { await saveAndTest(link: config) }
    }

    /// Puts the saved pairing back in the fields. A link's addresses mustn't stay there when it fails: the
    /// saved token would go to them.
    private func clearLink() {
        localText = ""
        remoteText = ""
        tokenText = ""
        loadConfig()
    }

    private func pastePairingLink() {
        guard let raw = UIPasteboard.general.string,
              let config = CompanionConfig(pairingString: raw)
        else {
            message = "The clipboard doesn't contain a meterkat://pair link."
            return
        }
        apply(config)
    }

    private func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
