import SwiftUI

struct KeysView: View {
    let library: CardLibrary
    let keys: KeysLibrary
    let vault: KeyVault
    @State private var selection = Section.dictionaries

    private enum Section: String, CaseIterable {
        case dictionaries = "Dictionaries"
        case savedKeys = "Saved Keys"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScreenHeading("KEY VAULT")
            Picker("", selection: $selection) {
                ForEach(Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 360)
            if selection == .dictionaries {
                DictionaryPanel(keys: keys)
            } else {
                KeyVaultPanel(vault: vault, library: library)
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { keys.reload(); vault.reload() }
    }
}
