import SwiftUI

struct SavedKeyDetailsView: View {
    let entry: KeyVaultEntry
    let vault: KeyVault
    let library: CardLibrary
    @State private var showsDelete = false
    @State private var errorMessage: String?

    private var associatedCard: SavedCard? {
        library.cards.first {
            $0.id == entry.cardID && $0.identity.technology == entry.technology.rawValue &&
                $0.identity.identifier == entry.physicalIdentifier
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(entry.name).fontWeight(.semibold)
            Text("\(entry.technology.rawValue) · \(entry.role.rawValue) · \(entry.keyByteCount)-byte")
            if let mode = entry.iclassMode { Text(mode.title) }
            if let card = associatedCard { Text("Library: " + card.name) }
            if let identifier = entry.physicalIdentifier { Text("Card: " + identifier) }
            if let application = entry.application { Text("Application: " + application) }
            if let sector = entry.sector { Text("Sector: \(sector)") }
            if let block = entry.block { Text("Block: \(block)") }
            Text("Source: " + entry.origin.rawValue.capitalized)
            if let method = entry.recoveryMethod { Text("Method: " + method) }
            Text(entry.verified ? "Verified" : "Not verified")
            Text("Added: " + entry.createdAt.formatted())
            if let date = entry.recoveredAt { Text("Recovered: " + date.formatted()) }
            if let date = entry.lastSuccessfulUse { Text("Last successful use: " + date.formatted()) }
            KeySecretControls(entry: entry, vault: vault)
            Button("Delete…", role: .destructive) { showsDelete = true }
            if let errorMessage { Text(errorMessage).foregroundStyle(TerminalTheme.orange) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .confirmationDialog("Delete \(entry.name)?", isPresented: $showsDelete, titleVisibility: .visible) {
            Button("Delete Key", role: .destructive) {
                do { try vault.delete(entry) }
                catch { errorMessage = error.localizedDescription }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the saved key from Key Vault and Keychain. Library records are kept.")
        }
    }
}
