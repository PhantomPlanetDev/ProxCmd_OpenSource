import SwiftUI

struct RecoveryPanel: View {
    let connection: ConnectionModel
    let keys: KeysLibrary
    let vault: KeyVault
    let recovery: RecoveryService
    @State private var selectedMethod: RecoveryMethod?
    @State private var selectedDictionaryID: UUID?
    @State private var showsRawOutput = false
    @State private var saveError: String?

    private var capabilities: [RecoveryCapability] {
        RecoveryCapabilityRegistry.capabilities(scan: connection.scanResult,
                                                connected: connection.canUseKeys,
                                                dictionaries: keys.dictionaries)
    }

    private var available: [RecoveryCapability] { capabilities.filter(\.available) }

    private var dictionaries: [KeyDictionary] {
        guard let selectedMethod else { return [] }
        return keys.dictionaries.filter { selectedMethod.compatibleFamilies.contains($0.family) && $0.isEnabled }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("CHECK KEYS").fontWeight(.semibold)
            Text("Tests keys from a dictionary. It does not derive or crack a new key.")
                .foregroundStyle(TerminalTheme.secondary)
            Text("CURRENT CARD").foregroundStyle(TerminalTheme.secondary)
            if let scan = connection.scanResult, scan.detection == .detected {
                Text(scan.technology ?? "Unknown card").fontWeight(.medium)
                if let identifier = scan.primaryIdentifier {
                    Text(identifier).foregroundStyle(TerminalTheme.secondary)
                }
            } else {
                Text("Scan a card to see available checks.").foregroundStyle(TerminalTheme.secondary)
            }
            if !available.isEmpty {
                Picker("Check", selection: $selectedMethod) {
                    Text("Choose a check").tag(nil as RecoveryMethod?)
                    ForEach(available) { capability in
                        Text(capability.method.rawValue).tag(capability.method as RecoveryMethod?)
                    }
                }
                Picker("Dictionary", selection: $selectedDictionaryID) {
                    Text("Choose a dictionary").tag(nil as UUID?)
                    ForEach(dictionaries) { item in
                        Text(item.name).tag(item.id as UUID?)
                    }
                }
                HStack {
                    Button("Check Keys") {
                        guard let selectedMethod,
                              let item = dictionaries.first(where: { $0.id == selectedDictionaryID }) else { return }
                        Task { await recovery.check(method: selectedMethod, dictionary: item,
                                                    keys: keys, connection: connection) }
                    }
                    .buttonStyle(TerminalButtonStyle(accented: true))
                    .disabled(selectedMethod == nil || selectedDictionaryID == nil ||
                              recovery.active || !connection.canUseKeys)
                    if recovery.active {
                        ProgressView().controlSize(.small)
                        Button("Stop") { recovery.cancel(connection: connection) }
                    }
                }
            } else if connection.scanResult != nil {
                Text("No supported check is ready. Scan a compatible card and enable a dictionary for it.")
                    .foregroundStyle(TerminalTheme.secondary)
            }
            if let error = recovery.errorMessage ?? saveError {
                Text(error).foregroundStyle(TerminalTheme.orange)
            }
            if let result = recovery.result {
                Text(outcomeTitle(result.outcome)).fontWeight(.semibold)
                    .foregroundStyle(result.outcome == .found || result.outcome == .partial ?
                                     TerminalTheme.green : TerminalTheme.orange)
                if let mode = result.iclassMode { Text(mode.title) }
                if result.iclassMode == .elite {
                    Text("Elite keys can be saved. Reading with an Elite key is not supported yet.")
                }
                if result.associatedPhysicalIdentifier == nil && !result.keys.isEmpty {
                    Text("Keys are not linked to a physical card.")
                        .foregroundStyle(TerminalTheme.secondary)
                }
                ForEach(result.keys.indices, id: \.self) { index in
                    let key = result.keys[index]
                    HStack {
                        Text(key.sector.map { "Sector \($0) · " } ?? "")
                        Text(key.role.rawValue)
                        Text(key.verified ? "Verified" : "Unverified")
                            .foregroundStyle(TerminalTheme.secondary)
                        Spacer()
                        Button("Save Key") {
                            do { try recovery.save(key, from: result, vault: vault); saveError = nil }
                            catch { saveError = error.localizedDescription }
                        }
                    }
                }
                Button(showsRawOutput ? "Hide Sensitive Output" : "Show Sensitive Output") {
                    showsRawOutput.toggle()
                }
                if showsRawOutput { RawOutputView(output: result.rawOutput) }
            }
        }
        .padding(12)
        .background(TerminalTheme.background)
        .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(TerminalTheme.border) }
        .onChange(of: selectedMethod) { _, _ in selectedDictionaryID = nil }
        .onChange(of: recovery.result?.rawOutput) { _, _ in showsRawOutput = false }
    }

    private func outcomeTitle(_ outcome: RecoveryOutcome) -> String {
        switch outcome {
        case .found: "KEYS FOUND"
        case .partial: "SOME KEYS FOUND"
        case .noKeyFound: "NO KEY MATCH"
        case .cancelled: "CHECK CANCELLED"
        case .unparsed: "RESULT UNKNOWN"
        case .cardChanged: "CARD CHANGED"
        }
    }
}
