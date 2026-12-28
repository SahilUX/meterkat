import AVFoundation
import SwiftUI
import VisionKit

/// Full-screen sheet that scans a `meterkat://pair` QR code with the camera
/// and hands back the parsed config. Present it with `.sheet` or
/// `.fullScreenCover`; it dismisses itself after a successful scan.
struct QRScannerSheet: View {
    var onScan: (CompanionConfig) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var access: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    private static let scannerHint = "Point the camera at the QR code shown by the Meterkat menu bar app or meterkat pair."
    @State private var hint = QRScannerSheet.scannerHint
    @State private var didScan = false

    var body: some View {
        NavigationStack {
            ZStack {
                // The camera is the one place a black ground is right.
                (showsCamera ? Color.black : Brand.ground).ignoresSafeArea()
                content
            }
            .safeAreaInset(edge: .bottom) {
                if showsCamera {
                    Text(hint)
                        .brandFont(.body)
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(Brand.ink)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Brand.ground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .padding(16)
                }
            }
            .brandNavigationTitle("Scan pairing code")
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                PhoneDismissToolbar()
            }
        }
        .brandSheet()
        .task {
            if access == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .video)
                access = AVCaptureDevice.authorizationStatus(for: .video)
            }
        }
    }

    private var showsCamera: Bool {
        access == .authorized && DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }

    @ViewBuilder
    private var content: some View {
        switch access {
        case .authorized:
            if DataScannerViewController.isSupported, DataScannerViewController.isAvailable {
                DataScannerRepresentable { handle($0, otherwise: "That QR code isn't a Meterkat pairing code.") }
                    .ignoresSafeArea()
            } else {
                unavailable("This device can't scan codes right now. Paste the pairing link instead.")
            }
        case .notDetermined:
            ProgressView()
        default:
            VStack(alignment: .leading, spacing: 8) {
                unavailable(hint == Self.scannerHint ? "Camera access is off for Meterkat." : hint)
                PasteButton(payloadType: String.self) { links in
                    guard let link = links.first else { return }
                    handle(link, otherwise: "The clipboard doesn't contain a Meterkat pairing link.")
                }
                .padding(.horizontal, 16)
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(PlainActionStyle())
                .underline()
                .padding(.horizontal, 16)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func unavailable(_ message: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "camera.metering.unknown")
                .accessibilityHidden(true)
            Text(message)
                .brandFont(.body)
        }
        .foregroundStyle(Brand.ink)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func handle(_ payload: String, otherwise rejection: String) {
        guard !didScan else { return }
        guard let config = CompanionConfig(pairingString: payload) else {
            hint = rejection
            return
        }
        didScan = true
        Haptics.play(.commit)
        onScan(config)
        dismiss()
    }
}

private struct DataScannerRepresentable: UIViewControllerRepresentable {
    var onPayload: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.onPayload = onPayload
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onPayload: onPayload) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onPayload: (String) -> Void

        init(onPayload: @escaping (String) -> Void) {
            self.onPayload = onPayload
        }

        func dataScanner(_ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for case let .barcode(code) in addedItems {
                if let payload = code.payloadStringValue { onPayload(payload) }
            }
        }

        func dataScanner(_ scanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            if case let .barcode(code) = item, let payload = code.payloadStringValue { onPayload(payload) }
        }
    }
}
