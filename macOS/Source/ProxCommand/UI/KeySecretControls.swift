import AppKit
import SwiftUI

struct KeySecretControls: View {
    let entry: KeyVaultEntry
    let vault: KeyVault
    @State private var presentation = KeySecretPresentation()

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(presentation.accessibilityState).foregroundStyle(TerminalTheme.secondary)
                Button(presentation.value == nil ? "Reveal Key" : "Hide Key") {
                    if presentation.value == nil { presentation.reveal(entry, in: vault) }
                    else { presentation.hide() }
                }
                Button("Copy Key") {
                    presentation.copy(entry, in: vault) { value in
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(value, forType: .string)
                    }
                }
            }
            if let value = presentation.value {
                Text(value).textSelection(.enabled).accessibilityLabel("Revealed key: " + value)
            }
            if let error = presentation.errorMessage { Text(error).foregroundStyle(TerminalTheme.orange) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityValue(presentation.accessibilityState)
        .onChange(of: entry.id) { _, _ in presentation.hide() }
        .onDisappear { presentation.hide() }
    }
}
