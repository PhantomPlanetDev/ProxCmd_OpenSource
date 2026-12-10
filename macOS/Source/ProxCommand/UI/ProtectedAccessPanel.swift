import SwiftUI

struct ProtectedAccessPanel: View {
    let connection: ConnectionModel
    let vault: KeyVault
    let access: ProtectedAccessService
    @State private var selectedKeyID: UUID?
    @State private var showsRawOutput = false

    private var eligibleKeys: [KeyVaultEntry] {
        SecurityToolsContext.savedKeys(vault.entries, csn: connection.scanResult?.primaryIdentifier)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("AUTHENTICATED ACCESS").fontWeight(.semibold)
            if eligibleKeys.isEmpty {
                Text("Add a standard 8-byte iCLASS key to Key Vault. Elite protected reads are not supported yet.")
                    .foregroundStyle(TerminalTheme.secondary)
            } else {
                Picker("Saved Key", selection: $selectedKeyID) {
                    Text("Choose a key").tag(nil as UUID?)
                    ForEach(eligibleKeys) { entry in
                        Text(entry.name).tag(entry.id as UUID?)
                    }
                }
                Button("Read with Saved Key") {
                    guard let entry = eligibleKeys.first(where: { $0.id == selectedKeyID }) else { return }
                    Task { await access.read(entry: entry, vault: vault, connection: connection) }
                }
                .buttonStyle(TerminalButtonStyle(accented: true))
                .disabled(selectedKeyID == nil || !connection.canProtectedRead || access.active)
            }
            if access.active { ProgressView().controlSize(.small) }
            if let error = access.errorMessage {
                Text(error).foregroundStyle(TerminalTheme.orange)
            }
            if let result = access.result {
                Text(resultTitle(result))
                    .foregroundStyle(result.outcome == .complete ? TerminalTheme.green : TerminalTheme.orange)
                if let csn = result.associatedCSN { Text(csn).foregroundStyle(TerminalTheme.secondary) }
                Button(showsRawOutput ? "Hide Raw Output" : "Show Raw Output") {
                    showsRawOutput.toggle()
                }
                if showsRawOutput { RawOutputView(output: result.rawOutput) }
            }
        }
        .padding(12)
        .background(TerminalTheme.background)
        .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(TerminalTheme.border) }
        .onChange(of: connection.scanResult?.primaryIdentifier) { _, _ in
            selectedKeyID = nil
            access.clear()
        }
        .onChange(of: access.result?.rawOutput) { _, _ in showsRawOutput = false }
    }

    private func resultTitle(_ result: ProtectedReadResult) -> String {
        switch result.outcome {
        case .complete: result.associatedCSN == nil ? "READ COMPLETE · CARD ID UNCONFIRMED" : "READ COMPLETE"
        case .unparsed: "READ RESULT UNKNOWN"
        case .cardChanged: "CARD CHANGED · SCAN AGAIN"
        }
    }
}
