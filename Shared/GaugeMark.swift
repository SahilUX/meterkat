import SwiftUI

/// The approved icon's gauge drawn at any size: an arc, a needle and a hub on
/// the 88-unit grid of `Icon/meterkat.svg`. Ink arc and hub; the needle is
/// amber, or ink on an amber tile.
struct GaugeMark: View {
    /// The arc and hub. Ink on white or black; on an amber tile it must be `onAmber`.
    var ink: Color = Brand.ink
    var needle: Color = Brand.amber
    /// Where the needle points: 0 is the left end of the arc, 1 the right.
    var value: Double = 0.62

    var body: some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width, proxy.size.height) / 88
            let hub = CGPoint(x: 44 * scale, y: 54 * scale)
            let angle = Double.pi * (1 - min(max(value, 0), 1))
            let tip = CGPoint(x: hub.x + CGFloat(cos(angle)) * 22 * scale,
                              y: hub.y - CGFloat(sin(angle)) * 22 * scale)
            ZStack {
                Path { path in
                    path.addArc(center: hub, radius: 24 * scale, startAngle: .degrees(180),
                                endAngle: .degrees(360), clockwise: false)
                }
                .stroke(ink, style: StrokeStyle(lineWidth: 6.5 * scale, lineCap: .round))
                Path { path in
                    path.move(to: hub)
                    path.addLine(to: tip)
                }
                .stroke(needle, style: StrokeStyle(lineWidth: 5 * scale, lineCap: .round))
                Circle()
                    .fill(ink)
                    .frame(width: 11 * scale, height: 11 * scale)
                    .position(hub)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// The small amber gauge that heads Settings: the icon's tile with an ink gauge.
struct AmberGaugeTile: View {
    var size: CGFloat = 40

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous)
            .fill(Brand.amber)
            .overlay { GaugeMark(ink: Brand.onAmber, needle: Brand.onAmber).padding(size * 0.1) }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
