import SwiftUI

/// Whether usage shows what's used or what's left. Pushed from Settings.
struct DisplaySettingsView: View {
    @EnvironmentObject private var store: UsageStore

    private var barMode: BarMode { store.settings.barMode }

    var body: some View {
        Form {
            Section {
                DisplaySample(mode: barMode)
            } header: {
                Text("Preview")
            }

            Section {
                Picker("Show usage as", selection: barModeBinding) {
                    ForEach(BarMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text(footer)
            }
        }
        .navigationTitle("Display")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var footer: String {
        "Graphs plot \(barMode == .used ? "usage" : "what's left") over the current window against an even pace to the reset, with a forecast from recent use. Applies to the app and widgets."
    }

    private var barModeBinding: Binding<BarMode> {
        Binding {
            store.settings.barMode
        } set: { mode in
            var settings = store.settings
            settings.barMode = mode
            store.updateSettings(settings)
        }
    }
}

/// A made-up 5-hour limit drawn in the chosen mode, so the effect of the
/// picker is obvious: 32% used, 45% of the window gone.
private struct DisplaySample: View {
    var mode: BarMode

    private static let usedPercent: Double = 32
    private static let elapsed: Double = 0.45
    private static let windowSeconds = 5 * 3600

    var body: some View {
        let now = Date.now
        let window = UsageWindow(
            id: WindowSlot.fiveHour.windowID,
            kind: "session",
            label: "5-hour",
            percent: Self.usedPercent,
            resetsAt: now.addingTimeInterval(Double(Self.windowSeconds) * (1 - Self.elapsed)),
            windowSeconds: Self.windowSeconds
        )
        VStack(alignment: .leading, spacing: 10) {
            SettingsValueRow("Sample 5-hour limit") {
                Text(mode.percentText(used: Self.usedPercent))
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            UsageChartView(window: window, providerID: ProviderID.claude.rawValue, mode: mode,
                           samples: Self.samples(now: now), now: now, isCompact: true)
        }
        .padding(.vertical, 6)
        .animation(.easeInOut(duration: 0.25), value: mode)
        .accessibilityElement(children: .combine)
    }

    /// An uneven climb from 0% at the window start to `usedPercent` now.
    private static func samples(now: Date) -> [UsageSample] {
        let start = now.addingTimeInterval(-Double(windowSeconds) * elapsed)
        let span = now.timeIntervalSince(start)
        let shape: [Double] = [0, 0.05, 0.18, 0.3, 0.34, 0.5, 0.66, 0.72, 0.85, 1]
        return shape.indices.map { index in
            let fraction = Double(index) / Double(shape.count - 1)
            return UsageSample(date: start.addingTimeInterval(span * fraction), percent: usedPercent * shape[index])
        }
    }
}
