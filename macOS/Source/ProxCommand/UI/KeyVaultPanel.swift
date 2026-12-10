import SwiftUI

struct KeyVaultPanel: View {
    let vault: KeyVault
    let library: CardLibrary
    @State private var query = ""
    @State private var family: KeyFamily?
    @State private var sort = KeyResourceSort.name
    @State private var selection: UUID?
    @State private var showsAdd = false

    private var visible: [KeyVaultEntry] {
        KeyResourcePresentation.savedKeys(vault.entries, query: query, family: family, sort: sort)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Individual keys stored securely in the macOS Keychain.")
                .foregroundStyle(TerminalTheme.secondary)
            HStack {
                TextField("Search saved keys", text: $query)
                Button("Add Key…") { showsAdd = true }
            }
            HStack {
                Picker("Technology", selection: $family) {
                    Text("All technologies").tag(nil as KeyFamily?)
                    ForEach(KeyFamily.allCases) { Text($0.rawValue).tag($0 as KeyFamily?) }
                }
                Picker("Sort", selection: $sort) {
                    ForEach(KeyResourceSort.allCases) { Text($0.rawValue).tag($0) }
                }
            }
            if let error = vault.errorMessage { Text(error).foregroundStyle(TerminalTheme.orange) }
            List(selection: $selection) {
                ForEach(KeyFamily.allCases.filter { family in visible.contains { $0.technology == family } }
                    .sorted { $0.rawValue < $1.rawValue }) { family in
                    Section(family.rawValue) {
                        ForEach(visible.filter { $0.technology == family }) { entry in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.name)
                                Text(KeyResourcePresentation.scope(entry))
                                    .foregroundStyle(TerminalTheme.secondary)
                            }
                            .tag(entry.id)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .frame(minHeight: 140)
            if visible.isEmpty { Text("No matching saved keys.").foregroundStyle(TerminalTheme.secondary) }
            if let entry = visible.first(where: { $0.id == selection }) {
                ScrollView {
                    SavedKeyDetailsView(entry: entry, vault: vault, library: library)
                        .id(entry.id)
                }
                .frame(maxHeight: 300)
            }
        }
        .sheet(isPresented: $showsAdd) { AddSavedKeyView(vault: vault) }
    }
}
