import SwiftUI

struct FirmwareInstallChecklist: View {
    let presentation: FirmwareInstallPresentation

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 10) {
            GridRow {
                Color.clear.frame(width: 16, height: 1)
                Text("UPDATE")
                Text("VERSION")
            }
            .foregroundStyle(TerminalTheme.secondary)
            ForEach(presentation.components, id: \.kind) { component in
                GridRow {
                    Image(systemName: component.isIncluded ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(component.isIncluded ? TerminalTheme.green : TerminalTheme.orange)
                    Text(component.kind.displayName)
                    Text(component.updateVersion ?? "")
                        .foregroundStyle(TerminalTheme.secondary)
                }
            }
        }
        .font(.system(size: 12, design: .monospaced))
    }
}
