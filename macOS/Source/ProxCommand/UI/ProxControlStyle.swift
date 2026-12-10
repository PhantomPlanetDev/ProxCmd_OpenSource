import SwiftUI

enum ProxControlRole {
    case primary
    case secondary
    case selected
    case safety
}

private struct ProxControlShape: InsettableShape {
    var insetAmount: CGFloat = 0
    private let chamfer: CGFloat = 5

    func path(in rect: CGRect) -> Path {
        let bounds = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let cut = min(chamfer, bounds.width / 4, bounds.height / 4)
        var path = Path()
        path.move(to: CGPoint(x: bounds.minX + cut, y: bounds.minY))
        path.addLine(to: CGPoint(x: bounds.maxX - cut, y: bounds.minY))
        path.addLine(to: CGPoint(x: bounds.maxX, y: bounds.minY + cut))
        path.addLine(to: CGPoint(x: bounds.maxX, y: bounds.maxY - cut))
        path.addLine(to: CGPoint(x: bounds.maxX - cut, y: bounds.maxY))
        path.addLine(to: CGPoint(x: bounds.minX + cut, y: bounds.maxY))
        path.addLine(to: CGPoint(x: bounds.minX, y: bounds.maxY - cut))
        path.addLine(to: CGPoint(x: bounds.minX, y: bounds.minY + cut))
        path.closeSubpath()
        return path
    }

    func inset(by amount: CGFloat) -> some InsettableShape {
        var shape = self
        shape.insetAmount += amount
        return shape
    }
}

struct ProxControlStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    let role: ProxControlRole

    private var ink: Color {
        role == .safety ? TerminalTheme.orange : TerminalTheme.green
    }

    private var edge: Color {
        if colorScheme == .light {
            return role == .safety || role == .selected ? TerminalTheme.orange : TerminalTheme.border
        }
        return switch role {
        case .primary, .selected: TerminalTheme.green.opacity(isHovered ? 0.85 : 0.55)
        case .secondary: isHovered ? TerminalTheme.green.opacity(0.7) : TerminalTheme.border.opacity(0.8)
        case .safety: TerminalTheme.orange.opacity(isHovered ? 0.95 : 0.72)
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: role == .secondary ? .medium : .semibold, design: .monospaced))
            .foregroundStyle(!isEnabled && colorScheme == .light ? TerminalTheme.disabled : ink)
            .padding(.horizontal, role == .secondary ? 8 : 14)
            .padding(.vertical, 8)
            .background {
                if colorScheme == .light {
                    ProxControlShape().fill(configuration.isPressed || role == .selected ? TerminalTheme.selectedBackground : TerminalTheme.input)
                } else if role != .secondary {
                    ProxControlShape()
                        .fill(configuration.isPressed ? ink.opacity(0.20) :
                                role == .safety ? TerminalTheme.orange.opacity(isHovered ? 0.12 : 0.08) :
                                TerminalTheme.green.opacity(isHovered ? 0.10 : 0.055))
                } else if configuration.isPressed || isHovered {
                    ProxControlShape().fill(TerminalTheme.green.opacity(configuration.isPressed ? 0.08 : 0.035))
                }
            }
            .overlay {
                if role != .secondary {
                    ProxControlShape()
                        .strokeBorder(edge, lineWidth: configuration.isPressed ? 1.5 : 1)
                } else {
                    Rectangle()
                        .fill(edge)
                        .frame(height: 1)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
            .overlay(alignment: .leading) {
                if role == .selected {
                    Rectangle()
                        .fill(TerminalTheme.orange)
                        .frame(width: 2, height: 12)
                        .padding(.leading, 5)
                }
            }
            .opacity(isEnabled ? 1 : colorScheme == .light ? 1 : 0.38)
            .contentShape(ProxControlShape())
            .onHover { isHovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
