import SwiftUI

struct DictionaryPanel: View {
    let keys: KeysLibrary
    @State private var query = ""
    @State private var family: KeyFamily?
    @State private var origin: KeyDictionaryOrigin?
    @State private var sort = KeyResourceSort.name
    @State private var selection: UUID?
    @State private var showsImport = false
    @State private var showsDownloads = false
    @State private var errorMessage: String?

    private var visible: [KeyDictionary] {
        KeyResourcePresentation.dictionaries(keys.dictionaries, query: query, family: family,
                                             origin: origin, sort: sort)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Candidate-key lists that compatible Security Tools can test against a card.")
                .foregroundStyle(TerminalTheme.secondary)
            HStack {
                TextField("Search dictionaries", text: $query)
                Button("Import…") { showsImport = true }
                Button("Download…") { showsDownloads = true }
            }
            HStack {
                Picker("Technology", selection: $family) {
                    Text("All technologies").tag(nil as KeyFamily?)
                    ForEach(KeyFamily.allCases) { Text($0.rawValue).tag($0 as KeyFamily?) }
                }
                Picker("Source", selection: $origin) {
                    Text("All sources").tag(nil as KeyDictionaryOrigin?)
                    ForEach([KeyDictionaryOrigin.bundledDefault, .user, .trustedDownload, .recovered, .deviceLocal], id: \.self) {
                        Text($0.rawValue).tag($0 as KeyDictionaryOrigin?)
                    }
                }
                Picker("Sort", selection: $sort) {
                    ForEach([KeyResourceSort.name, .technology]) { Text($0.rawValue).tag($0) }
                }
            }
            if let error = errorMessage ?? keys.errorMessage {
                Text(error).foregroundStyle(TerminalTheme.orange)
            }
            List(selection: $selection) {
                ForEach(DictionaryGroup.allCases) { group in
                    let members = visible.filter { group.contains($0) }
                    if !members.isEmpty {
                        Section(group.rawValue) {
                            ForEach(KeyFamily.allCases.filter { family in members.contains { $0.family == family } }) { family in
                                Text(family.rawValue).foregroundStyle(TerminalTheme.secondary).fontWeight(.semibold)
                                ForEach(members.filter { $0.family == family }) { item in
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.name)
                                        Text("\(item.keyCount) keys · \(KeyResourcePresentation.keySize(item.family)) · \(item.isEnabled ? "Enabled" : "Disabled")")
                                            .foregroundStyle(TerminalTheme.secondary)
                                    }
                                    .tag(item.id)
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .frame(minHeight: 140)
            if visible.isEmpty { Text("No matching dictionaries.").foregroundStyle(TerminalTheme.secondary) }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let item = visible.first(where: { $0.id == selection }) {
                        DictionaryDetailsView(dictionary: item, keys: keys)
                            .id(item.id)
                    }

                }
            }
            .frame(maxHeight: 300)
        }
        .sheet(isPresented: $showsImport) { DictionaryImportView(keys: keys) }
        .sheet(isPresented: $showsDownloads) { DictionaryDownloadsView(keys: keys) }

    }
}
