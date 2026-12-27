import SwiftUI

// The update flow's views. They read `UpdateController` from the
// environment and say "background helper" for the companion, with no
// version numbers. Colour and type follow docs/design-system.md: amber only
// as the "ready" block's fill, ink buttons, no outlines.

/// Settings > Platform: where Meterkat stands, Check now, and the automatic
/// check toggle.
struct UpdatesSettingsSection: View {
    @EnvironmentObject private var updates: UpdateController

    var body: some View {
        SettingsGroup(title: "Updates",
                      intro: "Updating Meterkat also updates its background helper, in one step.") {
            UpdateStatus(placement: .settings)
            SettingsToggle(title: "Automatically check for updates", isOn: $updates.automaticallyChecks)
        }
    }
}

/// The top of the popover. Only shows while there's something to act on or
/// watch: an update that's ready, one in progress, a failure, or the
/// finished note. One line to place: `UpdateBanner()`.
struct UpdateBanner: View {
    @EnvironmentObject private var updates: UpdateController

    var body: some View {
        if isVisible {
            // A little more room than the popover's 12 pt rhythm sets it
            // apart from the header below without a divider.
            UpdateStatus(placement: .popover)
                .padding(.bottom, 6)
        }
    }

    private var isVisible: Bool {
        switch updates.flow.phase {
        case .idle, .checking, .upToDate: return false
        case .available: return !updates.bannerSnoozed
        default: return true
        }
    }
}

/// The two steps, Meterkat and Background helper, each waiting, in
/// progress, done or failed. Icons carry the state, not colour.
struct UpdateProgressList: View {
    let flow: UpdateFlow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            UpdateStepRow(name: "Meterkat", status: flow.appStep, detail: flow.stepDetail(isApp: true))
            UpdateStepRow(name: "Background helper", status: flow.helperStep, detail: flow.stepDetail(isApp: false))
        }
    }
}

// MARK: - Shared pieces

/// Where the status is drawn: the popover gets Later, Settings gets Check now.
enum UpdatePlacement {
    case popover
    case settings
}

/// The status for the current phase.
struct UpdateStatus: View {
    @EnvironmentObject private var updates: UpdateController
    let placement: UpdatePlacement

    var body: some View {
        switch updates.flow.phase {
        case .idle:
            // Ticks so "Last checked …" stays true while Settings is open.
            OnScreenMinutes { _ in
                statusLine(updates.lastChecked == nil ? "Meterkat hasn't checked for updates yet"
                                                      : "Meterkat is up to date",
                           meta: lastCheckedText)
            }
        case .checking:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Checking for updates…").brandFont(.label).foregroundStyle(Brand.ink)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
        case .upToDate:
            statusLine("Meterkat is up to date", meta: "Checked just now")
        case .available(let offer):
            UpdateOfferBlock(offer: offer, showsLater: placement == .popover)
        case .downloading, .extracting, .readyToInstall, .installing, .companionUpdating, .allDone, .failed:
            UpdateProgressBlock(placement: placement)
        }
    }

    private var lastCheckedText: String? {
        guard let date = updates.lastChecked else {
            return updates.automaticallyChecks ? "Meterkat checks once a day." : nil
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return "Last checked \(formatter.localizedString(for: date, relativeTo: max(.now, date)))"
    }

    private func statusLine(_ title: String, meta: String?) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).brandFont(.label).foregroundStyle(Brand.ink)
                if let meta {
                    Text(meta).brandFont(.meta).foregroundStyle(Brand.inkSecondary)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if placement == .settings {
                Button("Check now") { updates.checkNow() }
                    .keyButtonStyle(UpdateSecondaryButtonStyle())
                    .disabled(!updates.canCheckForUpdates)
            }
        }
    }
}

/// "A new version of Meterkat is ready": the amber block with What's new
/// and the one Update button.
struct UpdateOfferBlock: View {
    @EnvironmentObject private var updates: UpdateController
    @Environment(\.brandContext) private var context
    let offer: UpdateFlow.Offer
    let showsLater: Bool

    private var offerTitle: String {
        if let version = offer.version, !version.isEmpty { return "Meterkat \(version) is ready" }
        return offer.includesApp ? "A new version of Meterkat is ready"
                                 : "Meterkat's background helper needs an update"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(offerTitle)
                .brandFont(.label)
            Group {
                if let whatsNew = offer.whatsNew {
                    Text("What's new: \(whatsNew)")
                } else if !offer.includesApp {
                    Text("It keeps Meterkat's numbers coming. Updating takes a few seconds.")
                }
            }
            .brandFont(context == .macPopover ? .meta : .body)
            .lineLimit(context == .macPopover ? 3 : 4)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 16) {
                // No default-action shortcut: Return in the popover must never start an update.
                Button("Update") { updates.update() }
                    .keyButtonStyle(UpdatePrimaryButtonStyle(onAmber: true))
                if showsLater {
                    Button("Later") { updates.later() }
                        .keyButtonStyle(UpdateSecondaryButtonStyle(onAmber: true))
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 6)
        }
        .foregroundStyle(Brand.onAmber)
        .padding(context == .macPopover ? 12 : 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Brand.amber, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// An update under way, finished, or stopped: a headline, the two steps,
/// and Try again or OK.
struct UpdateProgressBlock: View {
    @EnvironmentObject private var updates: UpdateController
    let placement: UpdatePlacement

    var body: some View {
        let flow = updates.flow
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if case .failed = flow.phase {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .accessibilityHidden(true)
                    }
                    Text(headline(flow)).brandFont(.label)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Brand.ink)
                if let detail = detail(flow) {
                    Text(detail).brandFont(.meta).foregroundStyle(Brand.inkSecondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            UpdateProgressList(flow: flow)
            actions(flow)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, placement == .settings ? 4 : 0)
    }

    private func headline(_ flow: UpdateFlow) -> String {
        switch flow.phase {
        case .failed(_, let message): return message
        case .allDone: return flow.appUpdated ? "Meterkat is updated" : "The background helper is updated"
        case .companionUpdating: return flow.appUpdated ? "Finishing the update" : "Updating the background helper"
        case .installing, .readyToInstall: return "Meterkat will restart to finish"
        default: return "Updating Meterkat"
        }
    }

    private func detail(_ flow: UpdateFlow) -> String? {
        switch flow.phase {
        case .failed(.companion, _): return updates.errorDetail
        case .allDone: return "Everything is up to date."
        case .companionUpdating where flow.appUpdated: return "Updating the background helper."
        default: return nil
        }
    }

    @ViewBuilder
    private func actions(_ flow: UpdateFlow) -> some View {
        switch flow.phase {
        case .failed:
            HStack(spacing: 16) {
                Button("Try again") { updates.retry() }
                    .keyButtonStyle(UpdatePrimaryButtonStyle())
                Button("Later") { updates.acknowledge() }
                    .keyButtonStyle(UpdateSecondaryButtonStyle())
                Spacer(minLength: 0)
            }
        case .allDone:
            HStack {
                Button("OK") { updates.acknowledge() }
                    .keyButtonStyle(UpdateSecondaryButtonStyle())
                Spacer(minLength: 0)
            }
        default:
            EmptyView()
        }
    }
}

/// One step: an icon for its state, its name and a meta line.
struct UpdateStepRow: View {
    let name: String
    let status: UpdateFlow.StepStatus
    let detail: String

    var body: some View {
        HStack(spacing: 10) {
            icon
                .frame(width: 18, height: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).brandFont(.label).foregroundStyle(Brand.ink)
                Text(detail).brandFont(.meta).foregroundStyle(Brand.inkSecondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var icon: some View {
        switch status {
        case .waiting:
            Image(systemName: "circle.dotted").foregroundStyle(Brand.inkSecondary)
        case .inProgress(let progress):
            if let progress {
                ProgressView(value: progress).progressViewStyle(.circular).controlSize(.small).tint(Brand.ink)
            } else {
                ProgressView().controlSize(.small).tint(Brand.ink)
            }
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Brand.ink)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Brand.ink)
        case .notApplicable:
            Image(systemName: "minus.circle").foregroundStyle(Brand.inkSecondary)
        }
    }
}

// MARK: - Buttons

/// Ink fill, ground-coloured text, one line. On the amber block the fill is
/// `onAmber` with white text, so it reads the same in light and dark.
struct UpdatePrimaryButtonStyle: ButtonStyle {
    var onAmber = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brandFont(.label)
            .lineLimit(1)
            .foregroundStyle(onAmber ? Color.white : Brand.ground)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(onAmber ? Brand.onAmber : Brand.ink,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .opacity(configuration.isPressed ? 0.75 : isEnabled ? 1 : 0.4)
            .contentShape(Rectangle())
    }
}

/// Plain label text in ink, no outline.
struct UpdateSecondaryButtonStyle: ButtonStyle {
    var onAmber = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brandFont(.label)
            .lineLimit(1)
            .foregroundStyle(onAmber ? Brand.onAmber : Brand.ink)
            .padding(.vertical, 6)
            .opacity(configuration.isPressed ? 0.6 : isEnabled ? 1 : 0.4)
            .contentShape(Rectangle())
    }
}
