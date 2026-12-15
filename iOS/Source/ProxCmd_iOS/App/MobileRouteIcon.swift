import SwiftUI

struct MobileRouteIcon: View {
    let route: MobileDestination
    var size: CGFloat = 22
    var body: some View {
        if route == .emulate {
            PM5EmulateIcon()
                .frame(width: size, height: size * 4 / 3)
                .scaleEffect(1.08)
                .accessibilityHidden(true)
        } else { Image(systemName: route.symbol) }
    }
}

private struct PM5EmulateIcon: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / 24, rect.height / 32)
        var outline = Path()
        for (halfWidth, height) in [(5.0, 2.9), (3.6, 5.15), (2.1, 7.3)] {
            outline.move(to: CGPoint(x: 12 - halfWidth, y: height))
            outline.addQuadCurve(to: CGPoint(x: 12 + halfWidth, y: height),
                                 control: CGPoint(x: 12, y: height - halfWidth * 0.78))
        }
        outline.addLines([CGPoint(x: 7.5, y: 9.5), CGPoint(x: 16.5, y: 9.5),
                          CGPoint(x: 18, y: 11), CGPoint(x: 18, y: 29.5),
                          CGPoint(x: 16.5, y: 31), CGPoint(x: 7.5, y: 31),
                          CGPoint(x: 6, y: 29.5), CGPoint(x: 6, y: 11)])
        outline.closeSubpath()
        outline.addLines([CGPoint(x: 6, y: 17.5), CGPoint(x: 10, y: 17.5),
                          CGPoint(x: 11.5, y: 19), CGPoint(x: 18, y: 19)])
        var icon = outline.strokedPath(StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        var details = Path(roundedRect: CGRect(x: 8, y: 11.5, width: 8, height: 3.2), cornerRadius: 0.5)
        for x in [12.0, 13.8, 15.6] {
            details.move(to: CGPoint(x: x, y: 17.25))
            details.addLine(to: CGPoint(x: x + 0.7, y: 16.1))
        }
        icon.addPath(details.strokedPath(StrokeStyle(lineWidth: 0.95, lineCap: .round)))
        return icon.applying(CGAffineTransform(translationX: rect.midX - 12 * scale, y: rect.midY - 16 * scale)
            .scaledBy(x: scale, y: scale))
    }
}
