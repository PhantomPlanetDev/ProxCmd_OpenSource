import SwiftUI

struct CaptureDepthView: View {
    let depth: CaptureDepth?

    var body: some View {
        if let depth {
            HStack(spacing: 4) {
                ForEach(CaptureDepth.allCases, id: \.rawValue) { stage in
                    Text(label(stage))
                        .foregroundStyle(stage.rawValue <= depth.rawValue ? TerminalTheme.green : TerminalTheme.secondary)
                    if stage != .deepData {
                        Text("→").foregroundStyle(TerminalTheme.secondary)
                    }
                }
            }
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Capture depth: " + label(depth))
        }
    }

    private func label(_ stage: CaptureDepth) -> String {
        switch stage {
        case .identified: "IDENTIFIED"
        case .read: "READ"
        case .deepData: "DEEP DATA"
        }
    }
}
