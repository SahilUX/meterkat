import UIKit
import UserNotifications

/// Shows notifications as banners while the app is in the foreground.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
        Task { await NotificationManager.clearDeliveredAlerts(presenting: notification) }
    }

    /// A tapped alert opens its provider, the way a widget does. Not the `async` form: UIKit wants the
    /// completion on the main thread, and that form can finish on another one and crash.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let key = response.notification.request.content.userInfo[NotificationManager.providerKey] as? String
        let url = response.actionIdentifier == UNNotificationDefaultActionIdentifier
            ? key.flatMap(ProviderUsage.appURL(identityKey:)) : nil
        DispatchQueue.main.async {
            if let url { UIApplication.shared.open(url) }
            completionHandler()
        }
    }
}

enum NotificationManager {
    private static let resetPrefix = "reset."
    private static let windowKey = "window"
    private static let cycleKey = "cycle"
    private static let computerKey = "computer"
    private static let alertIDKey = "alertID"
    /// The provider's `identityKey` in the `userInfo` of an alert.
    static let providerKey = "provider"

    private static var center: UNUserNotificationCenter { .current() }

    static func installDelegate() {
        center.delegate = NotificationDelegate.shared
    }

    @discardableResult
    static func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    static func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    /// Drops alerts and threshold history after forgetting the last companion.
    static func clearAlerts() async {
        let pending = await center.pendingNotificationRequests().map(\.identifier)
        center.removePendingNotificationRequests(withIdentifiers: pending.filter { $0.hasPrefix(resetPrefix) })
        let delivered = await center.deliveredNotifications().map { $0.request.identifier }
        center.removeDeliveredNotifications(withIdentifiers: delivered.filter {
            $0.hasPrefix(resetPrefix) || $0.hasPrefix(LimitWarning.identifierPrefix)
        })
        SharedStore.firedThresholds = []
    }

    /// Drops warnings whose limit has reset and all but the newest reset reminder of each account.
    /// Needs no snapshot. `presenting` is the notification being shown now.
    static func clearDeliveredAlerts(now: Date = .now, presenting: UNNotification? = nil) async {
        let delivered = await center.deliveredNotifications()
        let limits = AlertRules.live(SharedStore.firedThresholds, at: now)
        let settings = SharedStore.usageSettings
        let over = delivered.compactMap(limitWarning).filter {
            $0.identifier != presenting?.request.identifier && !AlertRules.keeps($0, live: limits, settings: settings, now: now)
        }
        remove(over.map(\.identifier)
            + AlertRules.supersededReminders(delivered.compactMap(resetReminder), presenting: presenting.flatMap(resetReminder)))
    }

    private static func remove(_ identifiers: [String]) {
        guard !identifiers.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    private static func limitWarning(_ notification: UNNotification) -> LimitWarning? {
        let request = notification.request
        let info = request.content.userInfo
        guard request.identifier.hasPrefix(LimitWarning.identifierPrefix),
              let identityKey = info[providerKey] as? String else { return nil }
        // 2.11.0 stored only the provider's key.
        let alertID = info[alertIDKey] as? String
            ?? ProviderUsage.alertID(providerID: String(identityKey.prefix { $0 != "|" }), identityKey: identityKey)
        return LimitWarning(
            identifier: request.identifier, alertID: alertID,
            windowID: info[windowKey] as? String
                ?? LimitWarning.windowID(inOldIdentifier: request.identifier, alertID: alertID),
            cycle: info[cycleKey] as? Double, computer: computer(info), date: notification.date)
    }

    private static func computer(_ info: [AnyHashable: Any]) -> UUID? {
        (info[computerKey] as? String).flatMap(UUID.init(uuidString:))
    }

    private static func resetReminder(_ notification: UNNotification) -> AlertRules.ResetReminder? {
        let request = notification.request
        guard request.identifier.hasPrefix(resetPrefix),
              let identityKey = request.content.userInfo[providerKey] as? String else { return nil }
        return .init(identifier: request.identifier, identityKey: identityKey, date: notification.date)
    }

    /// Schedules reset alerts and delivers limit alerts for a fresh snapshot,
    /// following each provider's settings. Safe to call from the app or from
    /// a background task.
    static func process(_ snapshot: UsageSnapshot, now: Date = .now) async {
        let settings = SharedStore.usageSettings
        await clearObsoleteAlerts(snapshot, settings: settings, now: now)
        await scheduleResetAlerts(snapshot, settings: settings, now: now)
        await deliverLimitAlerts(snapshot, settings: settings, now: now)
    }

    // MARK: Reset alerts

    private static func scheduleResetAlerts(_ snapshot: UsageSnapshot, settings: UsageSettings, now: Date) async {
        var wanted = Set<String>()
        for (provider, providerSettings) in AlertRules.alertingProviders(snapshot, settings: settings) {
            for window in provider.windows where providerSettings.announcesReset(of: window.id) {
                guard let resetsAt = window.resetsAt else { continue }
                let interval = resetsAt.timeIntervalSince(now)
                guard interval > 1, window.percent >= ProviderSettings.resetMinimumPercent else { continue }

                let identifier = "\(resetPrefix)\(provider.alertID).\(window.id)"
                wanted.insert(identifier)

                let content = UNMutableNotificationContent()
                content.title = "\(provider.name) \(limitName(window)) reset"
                if let account = provider.account { content.subtitle = account }
                content.body = "The scheduled reset time has passed. Refresh usage to confirm."
                content.sound = .default
                var info = [providerKey: provider.identityKey]
                info[computerKey] = provider.sourceClientID?.uuidString
                content.userInfo = info
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
                try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
            }
        }

        // Providers that failed this fetch keep whatever was scheduled before,
        // as long as they and the window are still turned on.
        let computers = Set(SharedStore.clients.map(\.id))
        let pending = await center.pendingNotificationRequests()
        let stale = pending.filter { request in
            let identifier = request.identifier
            guard identifier.hasPrefix(resetPrefix), !wanted.contains(identifier) else { return false }
            let parts = identifier.dropFirst(resetPrefix.count).split(separator: ".", maxSplits: 1).map(String.init)
            guard parts.count == 2,
                  AlertRules.keepsReminder(alertID: parts[0], computer: computer(request.content.userInfo),
                                           snapshot: snapshot, computers: computers) else { return true }
            guard let provider = snapshot.providers.first(where: { $0.alertID == parts[0] }) else {
                guard let id = ProviderID(rawValue: String(parts[0].split(separator: "_").first ?? "")) else { return true }
                return !(settings.isEnabled(id.rawValue) && settings[id].announcesReset(of: parts[1]))
            }
            return !(settings.isEnabled(provider.id) && settings.isShown(provider)
                && settings.alerts(for: provider).announcesReset(of: parts[1]))
        }.map(\.identifier)
        if !stale.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: stale)
        }
    }

    /// Clears the warnings and reminders this snapshot makes obsolete, and lets windows that
    /// refilled alert again.
    private static func clearObsoleteAlerts(_ snapshot: UsageSnapshot, settings: UsageSettings, now: Date) async {
        let delivered = await center.deliveredNotifications()
        let limits = AlertRules.updated(AlertRules.live(SharedStore.firedThresholds, at: now), snapshot: snapshot, settings: settings,
                                        computers: Set(SharedStore.clients.map(\.id)), now: now)
        SharedStore.firedThresholds = Set(limits.map(\.key))
        let over = delivered.compactMap(limitWarning).filter { !AlertRules.keeps($0, live: limits, settings: settings, now: now) }
        remove(over.map(\.identifier) + AlertRules.supersededReminders(delivered.compactMap(resetReminder)))
    }

    // MARK: Limit alerts

    private static func deliverLimitAlerts(_ snapshot: UsageSnapshot, settings: UsageSettings, now: Date) async {
        let limits = AlertRules.live(SharedStore.firedThresholds, at: now)
        for due in AlertRules.dueLimits(snapshot, settings: settings, live: limits, now: now) {
            let (provider, window) = (due.provider, due.window)
            let content = UNMutableNotificationContent()
            content.title = "\(provider.name) is nearing a limit"
            if let account = provider.account { content.subtitle = account }
            content.body = limitBody(provider: provider, window: window, percent: due.percent, mode: settings.barMode, now: now)
            content.sound = .default
            var info: [String: Any] = [providerKey: provider.identityKey, alertIDKey: due.fired.alertID, windowKey: window.id]
            info[cycleKey] = window.resetsAt?.timeIntervalSince1970
            info[computerKey] = provider.sourceClientID?.uuidString
            content.userInfo = info
            // Saved before posting: showing the alert starts a clean-up, which clears a warning without an entry.
            SharedStore.firedThresholds.insert(due.fired.key)
            do {
                try await center.add(UNNotificationRequest(identifier: due.identifier, content: content, trigger: nil))
            } catch {
                // Not posted, for example because notifications are off. The next refresh tries again.
                SharedStore.firedThresholds.remove(due.fired.key)
                continue
            }
            let earlier = await center.deliveredNotifications().compactMap(limitWarning).filter {
                $0.identifier != due.identifier && $0.isAbout(due.fired)
            }
            remove(earlier.map(\.identifier))
        }
    }

    // MARK: Wording

    /// "Claude 5-hour limit at 82% used — resets in 1 hr 12 min (Sat, 3:09 AM)",
    /// or "… at 18% left" when bars show what's remaining.
    private static func limitBody(provider: ProviderUsage, window: UsageWindow, percent: Double, mode: BarMode, now: Date) -> String {
        let usage = "\(provider.name) \(limitName(window)) at \(mode.percentText(used: percent))"
        guard let resetsAt = window.resetsAt, resetsAt > now else { return usage + "." }
        let reset = UsageFormat.resetTextDetailed(window, now: now)
        return "\(usage) — \(reset.prefix(1).lowercased())\(reset.dropFirst())"
    }

    /// "5-hour limit", "weekly limit", "Fable weekly limit", "monthly limit",
    /// "daily limit", "key credit limit".
    private static func limitName(_ window: UsageWindow) -> String {
        // Credit windows are labelled as limits already ("Key credit limit").
        if window.kind == "credit" { return window.label.prefix(1).lowercased() + window.label.dropFirst() }
        return "\(windowName(window).replacingOccurrences(of: " window", with: "")) limit"
    }

    /// "5-hour window", "weekly window", "Fable weekly window", "monthly window",
    /// "daily window", "<model> 5-hour window", "3-day window".
    private static func windowName(_ window: UsageWindow) -> String {
        if window.id.hasPrefix("five_hour_") { return "\(window.label) 5-hour window" }
        switch window.kind {
        case "weekly": return "weekly window"
        case "monthly": return "monthly window"
        case "daily": return "daily window"
        case "model":
            // "Fable weekly window", "2.5 Pro daily window"; a window named by its length
            // ("Spark 3-day") has no period word.
            guard let period = window.periodWord else { return "\(window.label) window" }
            return "\(window.label) \(period) window"
        default: return "\(window.label) window"
        }
    }
}
