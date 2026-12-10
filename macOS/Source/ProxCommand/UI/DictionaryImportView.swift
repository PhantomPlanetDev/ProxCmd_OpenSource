import SwiftUI
import UniformTypeIdentifiers

struct DictionaryImportView: View {
    let keys: KeysLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var family = KeyFamily.iclass
    @State private var mode = IClassKeyCheckMode.standard
    @State private var importing = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Import Dictionary").font(.headline)
            Picker("Technology", selection: $family) {
                ForEach(KeyFamily.allCases) { Text($0.rawValue).tag($0) }
            }
            Text(KeyResourcePresentation.keySize(family)).foregroundStyle(TerminalTheme.secondary)
            if family == .iclass {
                Picker("Check type", selection: $mode) {
                    ForEach(IClassKeyCheckMode.allCases) { Text($0.title).tag($0) }
                }
            }
            Text("Choose a candidate-key file. The original file is kept.")
            if let errorMessage { Text(errorMessage).foregroundStyle(TerminalTheme.orange) }
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }
                Spacer()
                Button("Choose File…") { importing = true }
                    .buttonStyle(TerminalButtonStyle(accented: true))
            }
        }
        .padding(24)
        .frame(width: 440)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in
            do {
                let url = try result.get()
                try keys.importUserDictionary(from: url, name: url.deletingPathExtension().lastPathComponent,
                    family: family, cardID: nil, iclassMode: family == .iclass ? mode : nil)
                dismiss()
            } catch { errorMessage = error.localizedDescription }
        }
    }
}
