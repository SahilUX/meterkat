import SwiftUI

/// Whether usage shows what's used or what's left. This is the only place the
/// switch exists. Pushed from Settings, under Appearance.
struct DisplaySettingsView: View {
    @EnvironmentObject private var store: UsageStore

    private var barMode: BarMode { store.settings.barMode }

    var body: some View {
        List {
            BrandSection("Preview") {
                DisplaySample(mode: barMode)
                    .listRowSeparator(.hidden)
            }

            BrandSection(footer: footer) {
                Picker("Show usage as", selection: barModeBinding) {
                    ForEach(BarMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
        .brandList()
        .navigationTitle("Show usage as")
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
        UsageChartView(window: window, providerID: ProviderID.claude.rawValue, mode: mode,
                       samples: Self.samples(now: now), now: now, isCompact: true,
                       showsHeader: true, providerName: "Sample", inspectable: false)
            .padding(.vertical, 6)
            .animation(.easeInOut(duration: 0.25), value: mode)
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

/// How to add Meterkat's widgets: where to find them and what each shows.
struct WidgetGuideView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Add a widget")
                        .brandFont(.title)
                        .foregroundStyle(Brand.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("Keep your limits one glance away.")
                        .brandFont(.body)
                        .foregroundStyle(Brand.inkSecondary)
                }
                group("Where", [
                    ("Home Screen", "Touch and hold the Home Screen, tap Edit, then Add Widget and choose Meterkat."),
                    ("Lock Screen", "Touch and hold the Lock Screen, tap Customize, then Lock Screen. Tap the widget area and choose Meterkat."),
                ])
                group("The four widgets", [
                    ("Usage Limit", "Pick a provider and one of its limits (touch and hold, then Edit Widget). Also on the Lock Screen, where the wide size shows all of the provider's limits."),
                    ("Provider Limits", "Every limit of one provider, on the Lock Screen or as a small Home Screen widget. Touch and hold, then Edit Widget, to pick the provider."),
                    ("Usage Overview", "The providers you've turned on, side by side."),
                    ("All Limits", "Every limit in one large widget."),
                ])
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .background(Brand.ground)
        .navigationTitle("Widgets")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func group(_ title: String, _ items: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .brandFont(.section)
                .foregroundStyle(Brand.ink)
                .accessibilityAddTraits(.isHeader)
            ForEach(items, id: \.0) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.0).brandFont(.label).foregroundStyle(Brand.ink)
                    Text(item.1)
                        .brandFont(.body)
                        .foregroundStyle(Brand.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
