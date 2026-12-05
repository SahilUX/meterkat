import Foundation

/// The 2026 redesign drops bars: every window is a graph. On the first launch
/// of a redesign build the saved usage style becomes `.graph` once, and
/// `designMigration2026 = 1` records that it ran. Used/remaining (`barMode`),
/// the selected provider and everything else stay exactly as saved. The old
/// keys stay in place so installed older builds keep reading them.
enum DesignMigration {
    static let key = "designMigration2026"
    static let version = 1

    /// The settings to save, or nil when the migration has already run.
    /// Only `usageStyle` changes.
    static func migrate(_ settings: UsageSettings, recordedVersion: Int) -> UsageSettings? {
        guard recordedVersion < version else { return nil }
        var migrated = settings
        migrated.usageStyle = .graph
        return migrated
    }

    /// iPhone: the shared `UsageSettings` in the App Group. Run before the
    /// store loads its settings.
    static func migrateSharedStore() {
        let defaults = SharedStore.defaults
        guard let migrated = migrate(SharedStore.usageSettings, recordedVersion: defaults.integer(forKey: key))
        else { return }
        SharedStore.usageSettings = migrated
        defaults.set(version, forKey: key)
    }

    /// Mac: the raw `panelStyle` string in the app's own defaults. Leaves
    /// every other key alone.
    static func migratePanelStyle(defaults: UserDefaults, styleKey: String) {
        guard defaults.integer(forKey: key) < version else { return }
        defaults.set(UsageStyle.graph.rawValue, forKey: styleKey)
        defaults.set(version, forKey: key)
    }
}
