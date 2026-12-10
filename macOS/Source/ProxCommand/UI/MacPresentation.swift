import AppKit
import SwiftUI

enum MacPresentation {
    static let compactSpacing: CGFloat = 6
    static let controlSpacing: CGFloat = 10
    static let sectionSpacing: CGFloat = 18
    static let panelPadding: CGFloat = 14
    static let windowPadding: CGFloat = 18
    static let cornerRadius: CGFloat = 6
    static let rowHeight: CGFloat = 36
    static let iconSize: CGFloat = 16
    static let body = Font.system(size: 12, design: .monospaced)
    static let heading = Font.system(size: 13, weight: .semibold, design: .monospaced)
    static let detail = Font.system(size: 11, design: .monospaced)
    static let transition = Animation.easeInOut(duration: 0.18)
}

struct ScreenHeading: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(MacPresentation.heading)
            .foregroundStyle(TerminalTheme.orange)
            .accessibilityAddTraits(.isHeader)
    }
}

struct WorkspaceEmptyState: View {
    let title: String
    let message: String
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(TerminalTheme.secondary)
                .accessibilityHidden(true)
            Text(title).font(MacPresentation.heading)
            Text(message).foregroundStyle(TerminalTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(MacPresentation.body)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .padding(MacPresentation.sectionSpacing)
    }
}

struct CopyableValue: View {
    let value: String
    var label = "Value"
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(value)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { copy() } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 11))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(hovering ? TerminalTheme.green : TerminalTheme.secondary.opacity(0.55))
            .help("Copy " + label.lowercased())
            .accessibilityLabel("Copy " + label)
        }
        .onHover { hovering = $0 }
        .contextMenu { Button("Copy " + label) { copy() } }
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }
}

extension View {
    func proxPanel() -> some View {
        padding(MacPresentation.panelPadding)
            .background(TerminalTheme.surface, in: RoundedRectangle(cornerRadius: MacPresentation.cornerRadius))
            .overlay {
                RoundedRectangle(cornerRadius: MacPresentation.cornerRadius)
                    .strokeBorder(TerminalTheme.border)
            }
    }
}
