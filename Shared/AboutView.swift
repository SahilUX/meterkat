import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif

/// The About screen, in the order `docs/design-system.md` sets for every
/// platform. No boxes, outlines or eyebrows: type and spacing group it.
struct AboutView: View {
    private static let site = URL(string: "https://sahilsaleem.com")!
    private static let privacy = URL(string: "https://sahilsaleem.com/apps/meterkat/privacy")!
    private static let feedback = URL(string: "mailto:support@sahilsaleem.com?subject=Meterkat%20feedback")!
    private static let source = URL(string: "https://github.com/SahilUX/meterkat")!
    private static let fontLicence = URL(string: "https://github.com/SahilUX/meterkat/blob/main/Shared/Fonts/OFL.txt")!
    private static let appLicence = URL(string: "https://github.com/SahilUX/meterkat/blob/main/LICENSE")!
    private static let tip = URL(string: "https://pay.ziina.com/sahil")!

    /// The tip row: Mac only, never in an iOS or watchOS build.
    static let platformShowsTip: Bool = {
        #if os(macOS)
        true
        #else
        false
        #endif
    }()

    /// Overridable so the visual proofs, which draw this on a Mac, show what the
    /// watch shows: no tip row, the drawn gauge tile, a fixed version.
    var showsTip = AboutView.platformShowsTip
    var versionText = AboutView.versionText
    var usesBundleIcon = true

    @ScaledMetric(relativeTo: .largeTitle) private var iconSize: CGFloat = 72

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    AppIconImage(size: iconSize, usesBundleIcon: usesBundleIcon)
                    Text("Meterkat")
                        .brandFont(.title)
                        .foregroundStyle(Brand.ink)
                        .accessibilityAddTraits(.isHeader)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(versionText)
                            .brandFont(.body)
                            .foregroundStyle(Brand.inkSecondary)
                        Text("Tracks your AI plan usage.")
                            .brandFont(.body)
                            .foregroundStyle(Brand.ink)
                    }
                }

                VStack(alignment: .leading, spacing: 16) {
                    AboutLink(title: "Made by Sahil Saleem", url: Self.site)
                    AboutLink(title: "Privacy policy", url: Self.privacy)
                    AboutLink(title: "Send feedback", url: Self.feedback)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Open-source licences")
                            .brandFont(.label)
                            .foregroundStyle(Brand.ink)
                        AboutLink(title: "Archivo, SIL Open Font License 1.1", url: Self.fontLicence, role: .meta)
                        AboutLink(title: "Meterkat, GNU AGPL 3.0", url: Self.appLicence, role: .meta)
                    }
                    AboutLink(title: "Source code on GitHub ↗\u{FE0E}", url: Self.source)
                    if showsTip {
                        AboutLink(title: "Leave a tip ↗\u{FE0E}", url: Self.tip)
                    }
                }

                Text("Your provider sign-ins stay on the computer running the companion. Meterkat's apps only read usage numbers from it.")
                    .brandFont(.body)
                    .foregroundStyle(Brand.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            #if os(watchOS)
            // The watch face is narrow; the system supplies the top and bottom margins.
            .padding(.horizontal, 4)
            #else
            .padding(16)
            #endif
        }
        #if os(watchOS)
        .containerBackground(Brand.ground, for: .navigation)
        #else
        .background(Brand.ground)
        #endif
    }

    /// "Version 2.7.0 (build 12)", from the bundle.
    static var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "Version \(version) (build \(build))"
    }
}

/// Underlined ink text that opens a link.
private struct AboutLink: View {
    let title: String
    let url: URL
    var role: BrandRole = .label

    var body: some View {
        Link(destination: url) {
            Text(title)
                .underline()
                .brandFont(role)
                .foregroundStyle(Brand.ink)
                .multilineTextAlignment(.leading)
                .frame(minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The app's own icon, or the gauge symbol on amber when the bundle has none to load.
private struct AppIconImage: View {
    let size: CGFloat
    var usesBundleIcon = true

    var body: some View {
        Group {
            if usesBundleIcon, let image = Self.bundleIcon {
                image
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    #if !os(macOS)
                    // iOS stores the icon unmasked; macOS draws its own shape.
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous))
                    #endif
            } else {
                AmberGaugeTile(size: size)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private static var bundleIcon: Image? {
        #if os(macOS)
        guard let icon = NSImage(named: NSImage.applicationIconName) else { return nil }
        return Image(nsImage: icon)
        #elseif canImport(UIKit) && !os(watchOS)
        // iOS builds the icon from the `.icon` bundle, which has no named raster to load:
        // UIImage(named:) asserts on it. The drawn gauge tile stands in.
        return nil
        #else
        return nil
        #endif
    }
}

#Preview {
    AboutView()
}
