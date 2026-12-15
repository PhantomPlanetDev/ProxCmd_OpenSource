import SwiftUI

struct MobileRouteIcon: View {
    let route: MobileDestination
    var body: some View {
        if route == .emulate {
            Canvas { context, size in
                let scale = size.width / 24
                var card = Path(roundedRect: CGRect(x: 8.5 * scale, y: 3.5 * scale, width: 7 * scale, height: 17 * scale), cornerRadius: scale)
                let center = CGPoint(x: 12 * scale, y: 12 * scale)
                for radius in [7.0, 10.0] {
                    card.addPath(Path { $0.addArc(center: center, radius: radius * scale, startAngle: .degrees(135), endAngle: .degrees(225), clockwise: false) })
                    card.addPath(Path { $0.addArc(center: center, radius: radius * scale, startAngle: .degrees(-45), endAngle: .degrees(45), clockwise: false) })
                }
                context.stroke(card, with: .foreground, style: StrokeStyle(lineWidth: 1.6 * scale, lineCap: .round))
            }.frame(width: 24, height: 24).accessibilityHidden(true)
        } else { Image(systemName: route.symbol) }
    }
}
