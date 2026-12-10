import SwiftUI

struct SecurityCheckView: View {
    let connection: ConnectionModel
    let library: CardLibrary
    let keys: KeysLibrary
    let security: SecurityService
    @State private var selectedDictionaryID: UUID?
    @State private var showsRawOutput = false

    private var choices: [KeyDictionary] {
        SecurityToolsContext.dictionaries(keys.dictionaries)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("KNOWN KEYS").fontWeight(.semibold)
            VStack(alignment: .leading, spacing: 9) {
                Text("Tests candidate keys against this card. It does not derive or crack a new key.")
                    .foregroundStyle(TerminalTheme.secondary)
                HStack {
                    Picker("Dictionary", selection: $selectedDictionaryID) {
                        Text("Select…").tag(nil as UUID?)
                        ForEach(choices) { item in Text(item.name).tag(item.id as UUID?) }
                    }
                    Button("Check Keys") {
                        guard let item = choices.first(where: { $0.id == selectedDictionaryID }) else { return }
                        security.checkKeys(using: item, connection: connection, keys: keys, library: library)
                    }
                    .buttonStyle(TerminalButtonStyle(accented: true))
                    .disabled(!choices.contains(where: { $0.id == selectedDictionaryID }) || !connection.canUseKeys)
                }
                if let selected = choices.first(where: { $0.id == selectedDictionaryID }) {
                    Text("Check type: " + selected.checkMode.title).foregroundStyle(TerminalTheme.secondary)
                }
                if choices.isEmpty { Text("Enable or import a compatible iCLASS dictionary in Key Vault.") }
                if connection.securityActive {
                    HStack {
                        Text("Checking…")
                        Button("Stop Check") { _ = connection.cancelOperation() }
                    }
                }
                if let error = security.errorMessage ?? connection.errorMessage {
                    Text(error).foregroundStyle(TerminalTheme.orange)
                }
                if let result = security.lastResult {
                    switch result.outcome {
                    case .matched:
                        Text("Key matched").fontWeight(.semibold)
                        if let source = security.dictionaryName { Text(source) }
                        Text(result.iclassMode.title)
                        if let csn = result.csn { Text("Card CSN: " + csn) }
                        if let entry = security.matchedEntry {
                            Text("Saved in Key Vault").foregroundStyle(TerminalTheme.secondary)
                            KeySecretControls(entry: entry, vault: security.vault)
                        }
                        if result.iclassMode == .elite {
                            Text("Elite keys can be checked and saved. Reading with an Elite key is not supported yet.")
                                .foregroundStyle(TerminalTheme.secondary)
                        }
                    case .noMatch:
                        Text("NO KNOWN KEY MATCH")
                    case .unknown:
                        Text("RESULT UNKNOWN").foregroundStyle(TerminalTheme.orange)
                    case .cardChanged:
                        Text("CARD CHANGED").foregroundStyle(TerminalTheme.orange)
                    }
                    Button(showsRawOutput ? "Hide Sensitive Output" : "Show Sensitive Output") {
                        showsRawOutput.toggle()
                    }
                    if showsRawOutput { RawOutputView(output: result.rawOutput) }
                }
                let records = security.history.filter { $0.csn == connection.scanResult?.primaryIdentifier }
                if !records.isEmpty {
                    Text("RECENT CHECKS").foregroundStyle(TerminalTheme.secondary)
                    ForEach(records.prefix(5)) { record in
                        Text("\(record.createdAt.formatted())  ·  \(record.outcome)")
                    }
                }
            }
            .padding(.top, 10)
        }
        .padding(12)
        .background(TerminalTheme.background)
        .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(TerminalTheme.border) }
        .onChange(of: security.lastResult?.rawOutput) { _, _ in showsRawOutput = false }
    }
}
