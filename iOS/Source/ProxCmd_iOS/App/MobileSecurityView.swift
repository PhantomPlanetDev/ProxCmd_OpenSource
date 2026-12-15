import SwiftUI

struct MobileSecurityView: View {
    let compactDuo: Bool
    @Environment(MobileData.self) private var data
    @Environment(MobileReader.self) private var reader
    @State private var dictionaryID: UUID?
    @State private var message: String?
    private var context: SecurityToolsContext { SecurityToolsContext(scan: reader.scan, information: reader.read, readMessage: nil) }
    var body: some View {
        ScrollView {
            MobileCard(title: "Security Tools") {
                if let operation = reader.operation { Text(operation); Button("Stop Key Check") { reader.stopOperation() } }
                else if context == .ready && reader.supportsCommands {
                    Text("iCLASS Dictionary Check")
                    Picker("Dictionary", selection: $dictionaryID) {
                        Text("Select dictionary").tag(Optional<UUID>.none)
                        ForEach(SecurityToolsContext.dictionaries(data.dictionaries)) { Text($0.name).tag(Optional($0.id)) }
                    }
                    Button("Check Keys") { check() }.disabled(dictionaryID == nil || data.readOnly)
                    Text("Tests selected keys against the current card. Matching secrets are saved in Key Vault.").font(.caption)
                } else { Text(context == .unsupported ? "No supported security workflow for this card." : "Scan and read an iCLASS card first.").font(.caption) }
                if let message { Text(message).font(.caption) }
            }.padding(.horizontal, 8).padding(.top, compactDuo ? 4 : 12).padding(.bottom, 12)
        }
    }
    private func check() {
        guard !data.readOnly, let dictionary = data.dictionaries.first(where: { $0.id == dictionaryID }), let csn = reader.read?.csn else { return }
        Task {
            do {
                let file = try data.dictionaryStore.verifiedFileURL(for: dictionary)
                let command = try SecurityCommand(dictionary: dictionary, fileURL: file)
                let result = try await reader.checkKeys(command, expectedCSN: csn, isReadOnly: { data.readOnly })
                let cardID = data.cards.first { $0.identity.identifier == result.csn && $0.identity.technology == "iCLASS / PicoPass" }?.id
                switch result.outcome {
                case .matched(let key):
                    _ = try data.vault.add(name: "Matched iCLASS key", hex: key, technology: .iclass, role: .other, physicalIdentifier: result.csn, cardID: cardID, origin: .dictionary, method: "iCLASS dictionary check", verified: true, iclassMode: result.iclassMode)
                    message = "Matched key saved in Key Vault."
                case .noMatch: message = "No matching key found."
                case .cardChanged: message = "The card changed. The result was not associated with your record."
                case .unknown: message = "The result could not be verified. No key was saved."
                }
                let store = SecurityCheckHistoryStore(rootURL: data.root.appending(path: "Keys/Checks"), secrets: KeychainKeySecretStore(service: "dev.singhsoftware.proxcmd.community.mobile.checks"))
                _ = try store.save(result, cardID: result.outcome == .cardChanged ? nil : cardID, matchedKeyDictionaryID: nil)
            } catch { message = error.localizedDescription }
        }
    }
}
