import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// The app's haptics outside the charts. Not for ordinary taps, navigation, scrolling or background events.
/// The system setting decides whether they are felt.
@MainActor
enum Haptics {
    enum Event {
        /// Moved to the next discrete value.
        case selection
        case toggle
        /// An action took hold: a scanned code, a dropped row.
        case commit
        /// The result of something the user is waiting on.
        case success, error
        /// A destructive action was confirmed.
        case warning
    }

    /// On a Mac only dragging has feedback, which the trackpad gives while a finger rests on it.
    static func play(_ event: Event) {
        #if os(iOS)
        switch event {
        case .selection: UISelectionFeedbackGenerator().selectionChanged()
        case .toggle: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .commit: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .warning: UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case .error: UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
        #elseif os(macOS)
        switch event {
        case .selection: NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        case .commit: NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        case .toggle, .success, .warning, .error: break
        }
        #endif
    }
}

/// System performers safely do nothing on hardware without haptic support.
/// iOS generators are kept so `prepare()` can warm the Taptic Engine at drag start.
final class ChartFeedback {
    #if os(iOS)
    private let selection = UISelectionFeedbackGenerator()
    private let impact = UIImpactFeedbackGenerator(style: .medium)
    #endif

    func prepare() {
        #if os(iOS)
        selection.prepare()
        impact.prepare()
        #endif
    }

    func perform(_ tick: ChartHaptics.Tick) {
        #if os(iOS)
        switch tick {
        case .selection: selection.selectionChanged()
        case .notable: impact.impactOccurred()
        }
        #elseif os(macOS)
        NSHapticFeedbackManager.defaultPerformer.perform(
            tick == .notable ? .levelChange : .alignment, performanceTime: .now)
        #endif
    }
}
