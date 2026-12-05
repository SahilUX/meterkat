import SwiftUI
import XCTest

final class ProviderLogoColorTests: XCTestCase {
    func testEveryProviderHasContrastingLightAndDarkLogoColors() throws {
        XCTAssertEqual(Set(UsageFormat.providerLogoPalette.keys), Set(ProviderID.allCases))
        for provider in ProviderID.allCases {
            let entry = try XCTUnwrap(UsageFormat.providerLogoPalette[provider])
            for (rgb, ground) in [(entry.light, UInt32(0xFFFFFF)), (entry.dark, UInt32(0x111111))] {
                XCTAssertGreaterThanOrEqual(contrast(rgb, ground), 3, provider.rawValue)
            }
        }
        // Both endpoints and intermediate colours in the Gemini gradient must be visible.
        for step in 0...100 {
            let t = Double(step) / 100
            let rgb = zip([0x42, 0x85, 0xF4], [0xEA, 0x43, 0x35]).reduce(UInt32(0)) { value, pair in
                (value << 8) | UInt32((Double(pair.0) * (1 - t) + Double(pair.1) * t).rounded())
            }
            XCTAssertGreaterThanOrEqual(contrast(rgb, 0xFFFFFF), 3)
            XCTAssertGreaterThanOrEqual(contrast(rgb, 0x111111), 3)
        }
    }

    private func luminance(_ rgb: UInt32) -> Double {
        let channels = [16, 8, 0].map { shift -> Double in
            let c = Double((rgb >> shift) & 255) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722
    }

    private func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}
