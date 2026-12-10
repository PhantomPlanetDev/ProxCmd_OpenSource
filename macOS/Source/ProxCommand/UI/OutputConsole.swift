import SwiftUI

struct OutputConsole: View {
    let output: String
    let clear: () -> Void
    var canClear = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("OUTPUT")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                Spacer()
                Button(action: clear) {
                    Label("Clear", systemImage: "trash")
                }
                .disabled(!canClear)
            }
            .padding(12)
            GeometryReader { geometry in
                ScrollView([.vertical, .horizontal]) {
                    Text(output.isEmpty ? "No output" : output)
                        .font(.system(size: 12, design: .monospaced))
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(minWidth: max(0, geometry.size.width - 28),
                               minHeight: max(0, geometry.size.height - 24), alignment: .topLeading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                }
            }
        }
        .background(TerminalTheme.background)
        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(TerminalTheme.border) }
    }
}
