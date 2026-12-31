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
    /// Overridable so the visual proofs, which draw this on a Mac, show what the
    /// watch shows: the drawn gauge tile and a fixed version.
    var versionText = AboutView.versionText
    var usesBundleIcon = false

    @State private var showingLicences = false

    @ScaledMetric(relativeTo: .largeTitle) private var iconSize: CGFloat = 96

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
                            .brandFont(.meta)
                            .foregroundStyle(Brand.inkSecondary)
                        Text("Tracks your AI plan usage.")
                            .brandFont(.body)
                            .foregroundStyle(Brand.ink)
                    }
                }

                VStack(alignment: .leading, spacing: 16) {
                    AboutLink(title: "Made by Sahil Saleem", url: Self.site)
                    AboutLink(title: "Privacy policy ↗\u{FE0E}", url: Self.privacy)
                    AboutLink(title: "Send feedback", url: Self.feedback, detail: "support@sahilsaleem.com")
                    Button { showingLicences = true } label: {
                        HStack {
                            Text("Open-source licences").brandFont(.label)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(Brand.inkSecondary)
                        }
                        .foregroundStyle(Brand.ink)
                        .frame(minHeight: 72)
                        .contentShape(Rectangle())
                    }
                    .keyPlainButtonStyle()
                    AboutLink(title: "GitHub ↗\u{FE0E}", url: Self.source)
                }

                Text("Meterkat on your computer sends each provider sign-in only to its own provider. The other apps only read usage numbers from it.")
                    .brandFont(.body)
                    .foregroundStyle(Brand.ink)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Meterkat is not affiliated with or endorsed by the AI providers it shows. Their names and logos belong to them.")
                    .brandFont(.meta)
                    .foregroundStyle(Brand.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            #if os(watchOS)
            // The watch face is narrow; the system supplies the top and bottom margins.
            .padding(.horizontal, 4)
            #else
            .padding(20)
            #endif
        }
        .sheet(isPresented: $showingLicences) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Open-source licences")
                        .font(.custom(Brand.Face.display.rawValue, size: 28, relativeTo: .title))
                        .accessibilityAddTraits(.isHeader)
                    AboutLink(title: "Archivo, SIL Open Font License 1.1", url: Self.fontLicence)
                    AboutLink(title: "Meterkat, GNU AGPL 3.0", url: Self.appLicence)
                    Button("Done") { showingLicences = false }
                        .font(.custom(Brand.Face.semiBold.rawValue, size: 16, relativeTo: .body))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .keyPlainButtonStyle()
                }
                .foregroundStyle(Brand.ink)
                .padding(20)
            }
            .background(Brand.raised)
            #if os(iOS)
            .presentationDetents([.fraction(0.9)])
            .presentationCornerRadius(28)
            .presentationDragIndicator(.visible)
            .presentationBackground(Brand.raised)
            #elseif os(macOS)
            .frame(minWidth: 340, minHeight: 380)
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
        return "Version \(version) (\(build))"
    }
}

/// A standard About link row with optional secondary detail.
private struct AboutLink: View {
    let title: String
    let url: URL
    var role: BrandRole = .label
    var detail: String? = nil

    var body: some View {
        Link(destination: url) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).brandFont(role)
                if let detail {
                    Text(detail).brandFont(.meta).foregroundStyle(Brand.inkSecondary)
                }
            }
            .foregroundStyle(Brand.ink)
            .multilineTextAlignment(.leading)
            .frame(minHeight: 72, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyLink(url)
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
