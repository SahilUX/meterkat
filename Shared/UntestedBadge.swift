import SwiftUI

/// Small orange capsule for providers the companion marks `untested`.
struct UntestedBadge: View {
    static let help = "Untested against real accounts. Numbers may be wrong."

    var body: some View {
        Text("Untested")
            .font(.caption2.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(Color.orange)
            .background(Color.orange.opacity(0.15), in: Capsule())
            .fixedSize()
            .help(Self.help)
            .accessibilityLabel(Self.help)
    }
}
