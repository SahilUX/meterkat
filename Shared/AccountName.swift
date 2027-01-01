import Foundation

/// How an account's name reads where there isn't room for all of it. Kept the same as
/// `AccountName` in the Android app: both run the same cases in their tests.
enum AccountName {
    /// The name of the account at `index` of a provider's visible accounts, in full.
    static func full(_ names: [String?], at index: Int) -> String {
        guard let name = clean(names[index]) else { return numbered(index) }
        return name.lowercased() == "default" ? "Default" : name
    }

    /// The same in at most `limit` characters and unlike any other account's: "second.account" for
    /// "second.account@example.com", "codex_2" for "~/.codex_2", and "Account 2" when no part of it does.
    static func short(_ names: [String?], at index: Int, limit: Int) -> String {
        guard clean(names[index]) != nil else { return numbered(index) }
        let own = reduced(names, at: index)
        let others = names.indices.filter { $0 != index }.map { reduced(names, at: $0).lowercased() }
        func isOnlyOne(_ text: String) -> Bool {
            let text = text.lowercased()
            return !others.contains { $0 == text || cut($0, to: limit).lowercased() == text }
        }
        if own.count <= limit { return isOnlyOne(own) || others.allSatisfy({ $0 != own.lowercased() }) ? own : numbered(index) }
        var kept = own
        while let end = kept.lastIndex(where: { "._-+ ".contains($0) }) {
            kept = String(kept[..<end])
            guard kept.count >= 3 else { break }
            if kept.count <= limit, !others.contains(where: { $0.hasPrefix(kept.lowercased()) }) { return kept }
        }
        let shortened = cut(own, to: limit)
        return isOnlyOne(shortened) ? shortened : numbered(index)
    }

    /// The full name with the places it may break onto a second line: before "@" and after ". _ -".
    static func wrapping(_ name: String) -> String {
        name.reduce(into: "") { text, character in
            if character == "@" { text.append("\u{200B}") }
            text.append(character)
            if "._-".contains(character) { text.append("\u{200B}") }
        }
    }

    private static func numbered(_ index: Int) -> String { "Account \(index + 1)" }

    private static func clean(_ name: String?) -> String? {
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return name
    }

    private static func cut(_ text: String, to limit: Int) -> String {
        text.count <= limit ? text : text.prefix(limit - 1).trimmingCharacters(in: CharacterSet(charactersIn: "._-+ ")) + "…"
    }

    /// The part that tells an account apart: an email's name (its domain when two share the name), a
    /// folder's own name, or what stands in brackets after a shared name.
    private static func reduced(_ names: [String?], at index: Int) -> String {
        let all = names.indices.map { part(full(names, at: $0)) }
        let own = all[index]
        guard all.filter({ $0.lowercased() == own.lowercased() }).count > 1 else { return own }
        let name = full(names, at: index)
        if let at = name.lastIndex(of: "@"), name.index(after: at) < name.endIndex, !name.hasSuffix(")") {
            return String(name[name.index(after: at)...])
        }
        return name
    }

    private static func part(_ name: String) -> String {
        if name.hasSuffix(")"), let open = name.range(of: " (", options: .backwards) {
            let label = String(name[open.upperBound...].dropLast())
            if !label.isEmpty { return part(label) }
        }
        if name.hasPrefix("~") || name.hasPrefix("/") || name.contains(":\\") {
            let last = name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? name
            let visible = last.drop { $0 == "." }
            return visible.isEmpty ? last : String(visible)
        }
        if let at = name.firstIndex(of: "@"), at > name.startIndex { return String(name[..<at]) }
        return name
    }
}

extension Array where Element == ProviderUsage {
    /// The entry of a detected account among its provider's. `others` are the ids of the provider's
    /// other detected accounts. The first account can be detected without the id its reading has, or
    /// with another one, so it also takes the one entry nobody else claims.
    func account(id: String?, isFirst: Bool, others: [String?]) -> ProviderUsage? {
        if let id, let entry = first(where: { $0.accountId == id }) { return entry }
        guard isFirst else { return nil }
        if let entry = first(where: { $0.accountId == nil }) { return entry }
        let unclaimed = filter { !others.contains($0.accountId) }
        return unclaimed.count == 1 ? unclaimed[0] : nil
    }
}

extension ProviderUsage {
    /// Set when the provider has several visible accounts (`UsageSettings.displayed`): 1, 2, …
    var accountNumber: Int? { accountPeers == nil ? nil : accountPosition.map { $0 + 1 } }

    /// "ChatGPT account 2" when the provider has several accounts, else its name.
    var numberedName: String { accountNumber.map { "\(name) account \($0)" } ?? name }

    /// The account's name in full, when there is another one to tell it from.
    var accountTitle: String? {
        guard let accountPeers, let accountPosition, accountPeers.indices.contains(accountPosition) else { return nil }
        return AccountName.full(accountPeers.map(\.name), at: accountPosition)
    }

    func shortAccount(_ limit: Int) -> String? {
        guard let accountPeers, let accountPosition, accountPeers.indices.contains(accountPosition) else { return nil }
        return AccountName.short(accountPeers.map(\.name), at: accountPosition, limit: limit)
    }

    /// "ChatGPT, account 2, second.account@example.com": what VoiceOver reads for the entry.
    func spokenName(_ provider: String) -> String {
        guard let accountNumber, let accountTitle else { return provider }
        let number = "account \(accountNumber)"
        return accountTitle.lowercased() == number ? "\(provider), \(number)" : "\(provider), \(number), \(accountTitle)"
    }
}
