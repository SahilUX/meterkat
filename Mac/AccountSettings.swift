import AppKit
import SwiftUI

extension CompanionModel {
    /// The account's entry in the last reading; nil while it is hidden.
    func usage(of account: DetectedAccount, in provider: DetectedProvider) -> ProviderUsage? {
        let entries = providers.filter { $0.id == provider.id }
        if let id = account.accountId, let entry = entries.first(where: { $0.accountId == id }) { return entry }
        return account.kind == .first ? entries.first { $0.accountId == nil } : nil
    }

    /// A provider's accounts as the app orders them, hidden ones in their place.
    func arranged(_ provider: DetectedProvider) -> [DetectedAccount] {
        let order = providers.map(\.identityKey)
        func place(_ account: DetectedAccount) -> Int {
            usage(of: account, in: provider).flatMap { order.firstIndex(of: $0.identityKey) } ?? .max
        }
        let shown = provider.accounts.filter { !$0.hidden }
        let places = shown.map(place)
        let sorted = shown.indices.sorted { places[$0] == places[$1] ? $0 < $1 : places[$0] < places[$1] }
        var visible = sorted.map { shown[$0] }[...]
        return provider.accounts.map { $0.hidden ? $0 : visible.removeFirst() }
    }

    /// Moves an account to another one's place, here, in the menu bar and in the widgets.
    func move(_ id: String, to target: String, of provider: DetectedProvider) {
        var accounts = arranged(provider).filter { !$0.hidden }
        guard id != target, let source = accounts.firstIndex(where: { $0.id == id }),
              let destination = accounts.firstIndex(where: { $0.id == target }) else { return }
        accounts.insert(accounts.remove(at: source), at: destination)
        let entries = accounts.compactMap { usage(of: $0, in: provider) }
        arrange { $0.reorderAccounts(entries) }
    }
}

/// A provider's accounts, one row each: its number in the app, its name and where it is from.
struct AccountList: View {
    @EnvironmentObject private var model: CompanionModel
    let provider: DetectedProvider
    let open: (String) -> Void
    @State private var target: String?

    var body: some View {
        let accounts = model.arranged(provider)
        let shown = accounts.filter { !$0.hidden }
        VStack(alignment: .leading, spacing: 4) {
            Text("Accounts")
                .brandFont(.section)
                .foregroundStyle(Brand.ink)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(accounts.enumerated()), id: \.element.id) { index, account in
                    row(account, name: AccountName.full(accounts.map(\.name), at: index),
                        number: shown.firstIndex { $0.id == account.id }.map { $0 + 1 })
                        .arrowKeysMoveRows(isFirst: index == 0, isLast: index == accounts.count - 1)
                        .modifier(MovableRow(id: account.id, visible: shown.map(\.id), target: $target) {
                            model.move($0, to: $1, of: provider)
                        })
                }
            }
        }
    }

    private func row(_ account: DetectedAccount, name: String, number: Int?) -> some View {
        let detail = AccountStatus.line(account, in: provider, usage: model.usage(of: account, in: provider))
        // Not a Button: on a Mac it takes the mouse press, and the row couldn't be dragged.
        return HStack(spacing: 12) {
            badge(number).frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .brandFont(.label)
                    .foregroundStyle(Brand.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: detail)
                    .brandFont(.meta)
                    .foregroundStyle(Brand.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Brand.inkSecondary)
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture { open(account.id) }
        .keyboardStop { open(account.id) }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open(account.id) }
        .accessibilityLabel([number.map { "Account \($0)" }, name, detail].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint("Opens this account's settings")
    }

    @ViewBuilder private func badge(_ number: Int?) -> some View {
        if let number {
            AccountBadge(number: number, size: 20, fontSize: 11)
        } else {
            Image(systemName: "eye.slash")
                .font(.system(size: 14))
                .foregroundStyle(Brand.inkSecondary)
        }
    }
}

/// Drags a row onto another one, or moves it with Option and the arrow keys, the menu or VoiceOver.
private struct MovableRow: ViewModifier {
    let id: String
    let visible: [String]
    @Binding var target: String?
    let move: (String, String) -> Void

    func body(content: Content) -> some View {
        if let index = visible.firstIndex(of: id), visible.count > 1 {
            let above = index > 0 ? visible[index - 1] : nil
            let below = index < visible.count - 1 ? visible[index + 1] : nil
            content
                .onKeyPress(keys: [.upArrow, .downArrow], phases: .down) { press in
                    guard press.modifiers.contains(.option) else { return .ignored }
                    if let other = press.key == .upArrow ? above : below { move(id, other) }
                    return .handled
                }
                .background(target == id ? Brand.ink.opacity(0.08) : .clear)
                .draggable(id)
                .dropDestination(for: String.self) { ids, _ in
                    guard let source = ids.first, visible.contains(source) else { return false }
                    move(source, id)
                    Haptics.play(.commit)
                    return true
                } isTargeted: { over in
                    if over { Haptics.play(.selection) }
                    target = over ? id : (target == id ? nil : target)
                }
                .contextMenu {
                    Button("Move Up") { if let above { move(id, above) } }.disabled(above == nil)
                    Button("Move Down") { if let below { move(id, below) } }.disabled(below == nil)
                }
                .accessibilityActions {
                    if let above { Button("Move up") { move(id, above) } }
                    if let below { Button("Move down") { move(id, below) } }
                }
        } else {
            content
        }
    }
}

enum AccountStatus {
    /// "Found in ~/.codex_2", "Added by you · Sign-in expired", "Hidden · Key saved".
    static func line(_ account: DetectedAccount, in provider: DetectedProvider, usage: ProviderUsage?) -> String {
        var parts = account.hidden ? ["Hidden"] : []
        if account.expired {
            parts += [account.kind == .folder ? "Added by you" : "Found in \(account.source ?? "")", "Sign-in expired"]
        } else if let usage, !usage.isOK, !usage.isNoPlan {
            parts += [account.kind == .folder || account.kind == .key ? "Added by you" : origin(account, in: provider), "Couldn't fetch usage"]
        } else {
            parts.append(origin(account, in: provider))
        }
        return parts.joined(separator: " · ")
    }

    static func origin(_ account: DetectedAccount, in provider: DetectedProvider) -> String {
        if account.kind == .key || (account.kind == .first && provider.savedKey) { return "Key saved" }
        return account.source.map { "Found in \($0)" } ?? "Found"
    }
}

/// One account of a provider that has several: whether it is shown, its key, and removing one that was added.
struct AccountPage: View {
    @EnvironmentObject private var model: CompanionModel
    @ObservedObject var setup: ProviderSetupModel
    let provider: DetectedProvider
    let account: DetectedAccount
    let back: () -> Void

    var body: some View {
        let names = model.arranged(provider)
        let index = names.firstIndex { $0.id == account.id } ?? 0
        let full = AccountName.full(names.map(\.name), at: index)
        let short = AccountName.short(names.map(\.name), at: index, limit: 24)
        let shown = names.filter { !$0.hidden }
        let isOnlyShown = !account.hidden && shown.count == 1
        let number = shown.count > 1 ? shown.firstIndex { $0.id == account.id }.map { $0 + 1 } : nil
        let line = AccountStatus.line(account, in: provider, usage: model.usage(of: account, in: provider))
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    ProviderLogo(providerID: provider.id)
                        .frame(width: 26, height: 26)
                        .accessibilityHidden(true)
                    Text(short)
                        .brandFont(.title)
                        .foregroundStyle(Brand.ink)
                        .accessibilityAddTraits(.isHeader)
                    if let number { AccountBadge(number: number, size: 20, fontSize: 11) }
                }
                if full != short {
                    Text(full)
                        .brandFont(.body)
                        .foregroundStyle(Brand.ink)
                        .textSelection(.enabled)
                }
                Text(verbatim: "\(provider.name) · \(line)")
                    .brandFont(.body)
                    .foregroundStyle(Brand.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            SettingsToggle(title: "Show this account",
                           detail: isOnlyShown
                               ? "This is the only account shown. To hide it, turn off \(provider.name)."
                               : "When off, Meterkat stops checking it, and it disappears here, in the menu bar and on your phone.",
                           isOn: Binding { !account.hidden } set: { setup.setHidden(!$0, account, of: provider) })
                .disabled(isOnlyShown || setup.busy.contains(provider.id))
            if account.kind == .key || (account.kind == .first && provider.takesKey) {
                ProviderKeyField(setup: setup, provider: provider, account: account.kind == .key ? account : nil, prominentSave: true)
            }
            if let error = setup.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .brandFont(.body)
                    .foregroundStyle(Brand.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            switch account.kind {
            case .key:
                remove(short, icon: "trash",
                       message: "Meterkat deletes the saved key and stops checking this account. Your \(provider.name) account stays as it is.")
            case .folder:
                remove(short, icon: "minus.circle",
                       message: "Meterkat stops checking this account. The folder and its sign-in stay on your Mac.")
            case .found:
                Text("Meterkat found this account by itself, so it can be hidden but not removed.")
                    .brandFont(.meta)
                    .foregroundStyle(Brand.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .first:
                if provider.takesKey, provider.savedKey { RemoveKeyAction(setup: setup, provider: provider) }
            }
        }
    }

    private func remove(_ name: String, icon: String, message: String) -> some View {
        DestructiveAction(title: "Remove \(name)", confirmTitle: "Remove \(name)?", message: message, icon: icon, fullWidth: false) {
            setup.remove(account, of: provider)
            back()
        }
        .disabled(setup.busy.contains(provider.id))
        .padding(.top, 16)
    }
}

/// Deletes the key of a provider's first account.
struct RemoveKeyAction: View {
    @ObservedObject var setup: ProviderSetupModel
    let provider: DetectedProvider

    var body: some View {
        DestructiveAction(
            title: "Remove Key",
            confirmTitle: "Remove the saved \(provider.name) key?",
            message: "Meterkat stops checking \(provider.name) with it until you save a key again.",
            fullWidth: false
        ) {
            setup.removeKey(for: provider)
        }
        .disabled(setup.busy.contains(provider.id))
        .padding(.top, 16)
    }
}

/// The plus on a provider's page: a second key with a name, or a folder another account is signed in to.
struct AddAccountSheet: View {
    @ObservedObject var setup: ProviderSetupModel
    let provider: DetectedProvider
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var key = ""
    @State private var folder: String?
    @State private var problem: AccountProblem?
    @State private var isSaving = false
    @State private var copied = false

    /// `name`, `folder` and `problem` prefill the sheet for `--render-settings`.
    init(setup: ProviderSetupModel, provider: DetectedProvider, name: String = "", folder: String? = nil, problem: AccountProblem? = nil) {
        self.setup = setup
        self.provider = provider
        _name = State(initialValue: name)
        _folder = State(initialValue: folder)
        _problem = State(initialValue: problem)
    }

    private var takesKey: Bool { provider.addsAccounts == .key }
    private var label: String { name.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    private var isComplete: Bool {
        takesKey ? !label.isEmpty && !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : folder != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New \(provider.name) account")
                .brandFont(.title)
                .foregroundStyle(Brand.ink)
                .accessibilityAddTraits(.isHeader)
            if takesKey { keyFields } else { folderFields }
            if case .other(let text) = problem { warning(text) }
            HStack(spacing: 20) {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyButtonStyle(PlainActionStyle())
                    .keyboardShortcut(.cancelAction)
                Button(isSaving ? "Adding…" : "Add account") { add() }
                    .keyButtonStyle(InkButtonStyle(), ring: 26)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isComplete || problem != nil || isSaving)
            }
            .padding(.top, 8)
        }
        .padding(24)
        .frame(width: 440)
        .background(Brand.ground)
    }

    @ViewBuilder private var keyFields: some View {
        VStack(alignment: .leading, spacing: 6) {
            BrandFieldLabel("Name")
            TextField("For example, work", text: $name)
                .textFieldStyle(BrandFieldStyle())
                .tint(Brand.ink)
                .onChange(of: name) { problem = nil }
            if case .name(let text) = problem {
                warning(text)
            } else {
                Text("Shown wherever this account is listed.").brandFont(.meta).foregroundStyle(Brand.inkSecondary)
            }
        }
        VStack(alignment: .leading, spacing: 6) {
            BrandFieldLabel(provider.keyName)
            SecureField(provider.keyName, text: $key)
                .textFieldStyle(BrandFieldStyle())
                .tint(Brand.ink)
                .onChange(of: key) { problem = nil }
            if case .key(let text) = problem { warning(text) }
        }
    }

    @ViewBuilder private var folderFields: some View {
        VStack(alignment: .leading, spacing: 6) {
            BrandFieldLabel("Sign-in folder")
            HStack(spacing: 14) {
                Text(folder.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "No folder chosen")
                    .brandFont(.body)
                    .foregroundStyle(folder == nil ? Brand.inkSecondary : Brand.ink)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .background(Brand.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Button("Choose…") { choose() }
                    .keyButtonStyle(PlainActionStyle())
            }
            if case .folder(let text) = problem { warning(text) }
        }
        if let command = provider.signInCommand {
            VStack(alignment: .leading, spacing: 8) {
                Text("Not signed in there yet? Run this in Terminal first, with a folder name of your own.")
                    .brandFont(.meta)
                    .foregroundStyle(Brand.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text(command)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Brand.ink)
                        .textSelection(.enabled)
                    Spacer(minLength: 8)
                    Button(copied ? "Copied" : "Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                        copied = true
                    }
                    .keyButtonStyle(PlainActionStyle())
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Brand.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .brandFont(.body)
            .foregroundStyle(Brand.ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.showsHiddenFiles = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        folder = url.path
        problem = nil
    }

    private func add() {
        if takesKey, let found = AccountProblem.check(name: label, in: provider) { problem = found; return }
        if let folder, let found = AccountProblem.check(folder: folder, in: provider) { problem = found; return }
        isSaving = true
        Task {
            let failure = await setup.add(to: provider, name: label, key: key, folder: folder)
            isSaving = false
            if let failure { problem = failure } else { dismiss() }
        }
    }
}

/// Why an account can't be added, beside the field it is about.
enum AccountProblem: Equatable {
    case name(String)
    case key(String)
    case folder(String)
    case other(String)

    static func check(name: String, in provider: DetectedProvider) -> AccountProblem? {
        if name.lowercased() == "default" { return .name("Choose another name. Meterkat uses default for the first account.") }
        guard provider.accounts.contains(where: { $0.name.lowercased() == name.lowercased() }) else { return nil }
        return .name("You already have an account called \(name).")
    }

    static func check(folder: String, in provider: DetectedProvider) -> AccountProblem? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        func resolved(_ path: String) -> String {
            let full = path.hasPrefix("~") ? home + path.dropFirst() : path
            return URL(fileURLWithPath: full).resolvingSymlinksInPath().standardizedFileURL.path
        }
        guard provider.accounts.compactMap(\.source).contains(where: { resolved($0) == resolved(folder) }) else { return nil }
        return .folder("This folder is already in the list.")
    }

    /// What `meterkat config` said when it saved nothing.
    init(_ error: Error, provider: DetectedProvider) {
        let said = error.localizedDescription
        if said.contains("No sign-in found") {
            self = .folder("No \(provider.name) sign-in in this folder. Sign in there first, then add it.")
        } else if said.contains("already uses this key") {
            self = .key("Another account already uses this key.")
        } else if said.contains("characters a key can't have") {
            self = .key("That key has characters a key can't have, such as a space or a line break. Copy it again.")
        } else {
            self = .other("Couldn't save the account. Try again.")
        }
    }
}
