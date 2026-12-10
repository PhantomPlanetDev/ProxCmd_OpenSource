import SwiftUI

struct DictionaryDownloadsView: View {
    let keys: KeysLibrary
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Official RRG Dictionaries").font(.headline)
            Text("Reviewed v4.23346 resources. Downloads are checked against their pinned SHA-256 hashes.")
                .foregroundStyle(TerminalTheme.secondary)
            ForEach(CuratedDictionaryCatalog.sources) { source in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(source.name)
                        Text(source.family.rawValue + " · " + KeyResourcePresentation.keySize(source.family))
                            .foregroundStyle(TerminalTheme.secondary)
                        if keys.isDownloaded(source) { Text("Downloaded · Verified · Current catalog version") }
                        else { Text("Available").foregroundStyle(TerminalTheme.secondary) }
                    }
                    Spacer()
                    if keys.downloadingIDs.contains(source.id) {
                        ProgressView().controlSize(.small)
                    } else if !keys.isDownloaded(source) {
                        Button("Download") { Task { await keys.download(source) } }
                    }
                }
            }
            if let error = keys.errorMessage { Text(error).foregroundStyle(TerminalTheme.orange) }
            HStack { Spacer(); Button("Done") { dismiss() } }
        }
        .padding(24)
        .frame(width: 560)
    }
}
