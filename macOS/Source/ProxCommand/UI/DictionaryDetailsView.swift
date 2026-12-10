import AppKit
import SwiftUI

struct DictionaryDetailsView: View {
    let dictionary: KeyDictionary
    let keys: KeysLibrary
    @State private var showsDelete = false
    @State private var showsProvenance = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(dictionary.name).fontWeight(.semibold)
            Text("\(dictionary.family.rawValue) · \(KeyResourcePresentation.keySize(dictionary.family)) · \(dictionary.keyCount) entries")
            Text("\(dictionary.origin.rawValue) · Verified on load")
                .foregroundStyle(TerminalTheme.secondary)
            if dictionary.family == .iclass {
                Text(dictionary.checkMode.title)
                if dictionary.checkMode == .elite {
                    Text("Candidate keys for iCLASS Elite checking. Elite protected reads are not supported.")
                        .foregroundStyle(TerminalTheme.secondary)
                }
            }
            Text("Available to compatible Security Tools.").foregroundStyle(TerminalTheme.secondary)
            Toggle("Enabled", isOn: Binding(get: { dictionary.isEnabled }, set: { value in
                do { try keys.setEnabled(value, for: dictionary) }
                catch { errorMessage = error.localizedDescription }
            }))
            .toggleStyle(.switch)
            .fixedSize()
            DisclosureRow("Source & Integrity", isExpanded: $showsProvenance) {
                VStack(alignment: .leading, spacing: 5) {
                    if let source = dictionary.sourceURL { Text(source) }
                    if let version = dictionary.version { Text("Version: " + version) }
                    if let revision = dictionary.upstreamRevision { Text("Source revision: " + revision) }
                    Text("SHA-256: " + dictionary.sha256)
                    if dictionary.origin != .bundledDefault { Text("Added: " + dictionary.createdAt.formatted()) }
                    if let count = dictionary.invalidLineCount, count > 0 { Text("Invalid lines: \(count)") }
                    if let count = dictionary.duplicateKeyCount, count > 0 { Text("Duplicate keys: \(count)") }
                    if let csn = dictionary.sourceCSN { Text("Source card: " + csn) }
                    if let id = dictionary.sourceDictionaryID { Text("Source dictionary: " + id.uuidString) }
                    if let id = dictionary.cardID { Text("Library record: " + id.uuidString) }
                    if let device = dictionary.deviceIdentifier { Text("Reader: " + device) }
                }
                .textSelection(.enabled)
                .foregroundStyle(TerminalTheme.secondary)
            }
            HStack {
                Button("Verify File") {
                    do { _ = try keys.fileURL(for: dictionary); errorMessage = "File verified." }
                    catch { errorMessage = error.localizedDescription }
                }
                Button("Show in Finder") {
                    do { NSWorkspace.shared.activateFileViewerSelecting([try keys.fileURL(for: dictionary)]) }
                    catch { errorMessage = error.localizedDescription }
                }
                if dictionary.canRemoveLocalCopy {
                    Button("Delete…", role: .destructive) { showsDelete = true }
                }
            }
            if let errorMessage { Text(errorMessage).foregroundStyle(TerminalTheme.orange) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .confirmationDialog("Delete \(dictionary.name)?", isPresented: $showsDelete, titleVisibility: .visible) {
            Button("Delete Local Copy", role: .destructive) {
                do { try keys.delete(dictionary) }
                catch { errorMessage = error.localizedDescription }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(dictionary.origin == .trustedDownload ?
                 "Only this downloaded copy will be removed. It remains available to download again." :
                 "Only this imported copy will be removed. The original file and saved keys are kept.")
        }
    }
}
