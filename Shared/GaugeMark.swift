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
        RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
            .fill(Brand.amber)
            .overlay { GaugeMark(ink: Brand.onAmber, needle: Brand.onAmber) }
            .overlay { IconSignature().fill(Brand.onAmber) }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The approved signature path from Icon/meterkat.svg, unchanged on its 88-unit grid.
private struct IconSignature: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 73.04, y: 81.2))
        path.addQuadCurve(to: CGPoint(x: 73.25, y: 81.96), control: CGPoint(x: 73.04, y: 81.61))
        path.addQuadCurve(to: CGPoint(x: 73.78, y: 82.57), control: CGPoint(x: 73.45, y: 82.31))
        path.addQuadCurve(to: CGPoint(x: 74.53, y: 82.98), control: CGPoint(x: 74.1, y: 82.84))
        path.addQuadCurve(to: CGPoint(x: 75.4, y: 83.13), control: CGPoint(x: 74.95, y: 83.13))
        path.addQuadCurve(to: CGPoint(x: 75.68, y: 83.11), control: CGPoint(x: 75.53, y: 83.13))
        path.addQuadCurve(to: CGPoint(x: 75.94, y: 83.02), control: CGPoint(x: 75.82, y: 83.08))
        path.addQuadCurve(to: CGPoint(x: 76.13, y: 82.86), control: CGPoint(x: 76.05, y: 82.96))
        path.addQuadCurve(to: CGPoint(x: 76.2, y: 82.61), control: CGPoint(x: 76.2, y: 82.76))
        path.addQuadCurve(to: CGPoint(x: 76, y: 82.04), control: CGPoint(x: 76.2, y: 82.33))
        path.addQuadCurve(to: CGPoint(x: 75.47, y: 81.49), control: CGPoint(x: 75.8, y: 81.76))
        path.addQuadCurve(to: CGPoint(x: 74.72, y: 80.93), control: CGPoint(x: 75.14, y: 81.21))
        path.addQuadCurve(to: CGPoint(x: 73.86, y: 80.38), control: CGPoint(x: 74.3, y: 80.66))
        path.addQuadCurve(to: CGPoint(x: 73, y: 79.83), control: CGPoint(x: 73.42, y: 80.11))
        path.addQuadCurve(to: CGPoint(x: 72.25, y: 79.28), control: CGPoint(x: 72.57, y: 79.56))
        path.addQuadCurve(to: CGPoint(x: 71.72, y: 78.72), control: CGPoint(x: 71.92, y: 79))
        path.addQuadCurve(to: CGPoint(x: 71.51, y: 78.15), control: CGPoint(x: 71.51, y: 78.44))
        path.addQuadCurve(to: CGPoint(x: 71.65, y: 77.64), control: CGPoint(x: 71.51, y: 77.88))
        path.addQuadCurve(to: CGPoint(x: 72.03, y: 77.21), control: CGPoint(x: 71.79, y: 77.4))
        path.addQuadCurve(to: CGPoint(x: 72.57, y: 76.87), control: CGPoint(x: 72.26, y: 77.02))
        path.addQuadCurve(to: CGPoint(x: 73.21, y: 76.62), control: CGPoint(x: 72.87, y: 76.72))
        path.addQuadCurve(to: CGPoint(x: 73.88, y: 76.46), control: CGPoint(x: 73.54, y: 76.51))
        path.addQuadCurve(to: CGPoint(x: 74.53, y: 76.41), control: CGPoint(x: 74.22, y: 76.41))
        path.addQuadCurve(to: CGPoint(x: 75.02, y: 76.42), control: CGPoint(x: 74.75, y: 76.41))
        path.addQuadCurve(to: CGPoint(x: 75.53, y: 76.48), control: CGPoint(x: 75.29, y: 76.43))
        path.addQuadCurve(to: CGPoint(x: 75.92, y: 76.64), control: CGPoint(x: 75.77, y: 76.54))
        path.addQuadCurve(to: CGPoint(x: 76.08, y: 76.93), control: CGPoint(x: 76.08, y: 76.74))
        path.addQuadCurve(to: CGPoint(x: 76.06, y: 77.09), control: CGPoint(x: 76.08, y: 76.99))
        path.addQuadCurve(to: CGPoint(x: 75.94, y: 77.39), control: CGPoint(x: 76.04, y: 77.18))
        path.addQuadCurve(to: CGPoint(x: 75.72, y: 77.69), control: CGPoint(x: 75.85, y: 77.59))
        path.addQuadCurve(to: CGPoint(x: 75.4, y: 77.79), control: CGPoint(x: 75.59, y: 77.79))
        path.addQuadCurve(to: CGPoint(x: 74.81, y: 77.72), control: CGPoint(x: 75.12, y: 77.79))
        path.addQuadCurve(to: CGPoint(x: 74.18, y: 77.66), control: CGPoint(x: 74.49, y: 77.66))
        path.addQuadCurve(to: CGPoint(x: 73.83, y: 77.67), control: CGPoint(x: 74.01, y: 77.66))
        path.addQuadCurve(to: CGPoint(x: 73.52, y: 77.73), control: CGPoint(x: 73.66, y: 77.69))
        path.addQuadCurve(to: CGPoint(x: 73.28, y: 77.86), control: CGPoint(x: 73.37, y: 77.78))
        path.addQuadCurve(to: CGPoint(x: 73.2, y: 78.08), control: CGPoint(x: 73.2, y: 77.95))
        path.addQuadCurve(to: CGPoint(x: 73.38, y: 78.37), control: CGPoint(x: 73.2, y: 78.21))
        path.addQuadCurve(to: CGPoint(x: 73.88, y: 78.74), control: CGPoint(x: 73.57, y: 78.54))
        path.addQuadCurve(to: CGPoint(x: 74.59, y: 79.17), control: CGPoint(x: 74.19, y: 78.93))
        path.addQuadCurve(to: CGPoint(x: 75.4, y: 79.68), control: CGPoint(x: 74.99, y: 79.41))
        path.addQuadCurve(to: CGPoint(x: 76.21, y: 80.25), control: CGPoint(x: 75.81, y: 79.95))
        path.addQuadCurve(to: CGPoint(x: 76.92, y: 80.89), control: CGPoint(x: 76.61, y: 80.55))
        path.addQuadCurve(to: CGPoint(x: 77.42, y: 81.61), control: CGPoint(x: 77.23, y: 81.23))
        path.addQuadCurve(to: CGPoint(x: 77.6, y: 82.39), control: CGPoint(x: 77.6, y: 81.98))
        path.addQuadCurve(to: CGPoint(x: 77.38, y: 83.25), control: CGPoint(x: 77.6, y: 82.88))
        path.addQuadCurve(to: CGPoint(x: 76.8, y: 83.88), control: CGPoint(x: 77.15, y: 83.63))
        path.addQuadCurve(to: CGPoint(x: 76.01, y: 84.26), control: CGPoint(x: 76.44, y: 84.14))
        path.addQuadCurve(to: CGPoint(x: 75.17, y: 84.39), control: CGPoint(x: 75.58, y: 84.39))
        path.addQuadCurve(to: CGPoint(x: 74.33, y: 84.29), control: CGPoint(x: 74.75, y: 84.39))
        path.addQuadCurve(to: CGPoint(x: 73.5, y: 84.01), control: CGPoint(x: 73.9, y: 84.19))
        path.addQuadCurve(to: CGPoint(x: 72.76, y: 83.57), control: CGPoint(x: 73.11, y: 83.83))
        path.addQuadCurve(to: CGPoint(x: 72.16, y: 83), control: CGPoint(x: 72.42, y: 83.32))
        path.addQuadCurve(to: CGPoint(x: 71.76, y: 82.31), control: CGPoint(x: 71.91, y: 82.68))
        path.addQuadCurve(to: CGPoint(x: 71.62, y: 81.54), control: CGPoint(x: 71.62, y: 81.94))
        path.addQuadCurve(to: CGPoint(x: 71.64, y: 81.19), control: CGPoint(x: 71.62, y: 81.37))
        path.addQuadCurve(to: CGPoint(x: 71.73, y: 80.89), control: CGPoint(x: 71.66, y: 81.02))
        path.addQuadCurve(to: CGPoint(x: 71.9, y: 80.67), control: CGPoint(x: 71.79, y: 80.75))
        path.addQuadCurve(to: CGPoint(x: 72.18, y: 80.58), control: CGPoint(x: 72.01, y: 80.58))
        path.addQuadCurve(to: CGPoint(x: 72.3, y: 80.59), control: CGPoint(x: 72.23, y: 80.58))
        path.addQuadCurve(to: CGPoint(x: 72.54, y: 80.66), control: CGPoint(x: 72.37, y: 80.6))
        path.addQuadCurve(to: CGPoint(x: 72.89, y: 80.85), control: CGPoint(x: 72.74, y: 80.72))
        path.addQuadCurve(to: CGPoint(x: 73.04, y: 81.2), control: CGPoint(x: 73.04, y: 80.99))
        path.closeSubpath()
        path.move(to: CGPoint(x: 79.9, y: 83.88))
        path.addQuadCurve(to: CGPoint(x: 79.53, y: 83.82), control: CGPoint(x: 79.7, y: 83.88))
        path.addQuadCurve(to: CGPoint(x: 79.22, y: 83.65), control: CGPoint(x: 79.35, y: 83.75))
        path.addQuadCurve(to: CGPoint(x: 79.02, y: 83.4), control: CGPoint(x: 79.09, y: 83.54))
        path.addQuadCurve(to: CGPoint(x: 78.95, y: 83.09), control: CGPoint(x: 78.95, y: 83.25))
        path.addQuadCurve(to: CGPoint(x: 79.18, y: 82.63), control: CGPoint(x: 78.95, y: 82.8))
        path.addQuadCurve(to: CGPoint(x: 79.79, y: 82.45), control: CGPoint(x: 79.41, y: 82.45))
        path.addQuadCurve(to: CGPoint(x: 80.13, y: 82.51), control: CGPoint(x: 79.96, y: 82.45))
        path.addQuadCurve(to: CGPoint(x: 80.42, y: 82.69), control: CGPoint(x: 80.3, y: 82.58))
        path.addQuadCurve(to: CGPoint(x: 80.63, y: 82.94), control: CGPoint(x: 80.55, y: 82.8))
        path.addQuadCurve(to: CGPoint(x: 80.7, y: 83.24), control: CGPoint(x: 80.7, y: 83.08))
        path.addQuadCurve(to: CGPoint(x: 80.49, y: 83.71), control: CGPoint(x: 80.7, y: 83.54))
        path.addQuadCurve(to: CGPoint(x: 79.9, y: 83.88), control: CGPoint(x: 80.27, y: 83.88))
        path.closeSubpath()
        return path.applying(CGAffineTransform(scaleX: rect.width / 88, y: rect.height / 88))
    }
}
