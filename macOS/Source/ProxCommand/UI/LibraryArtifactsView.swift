import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LibraryArtifactsView: View {
    let card: SavedCard
    let library: CardLibrary
    @State private var artifacts: [LibraryArtifact] = []
    @State private var snapshotName = ""
    @State private var dumpName = ""
    @State private var captureName = ""
    @State private var backupName = ""
    @State private var selectedDumpID: UUID?
    @State private var importingDump = false
    @State private var importingCapture = false
    @State private var errorMessage: String?
    @State private var showsEvidence = false

    private var dumps: [LibraryArtifact] { artifacts.filter { $0.kind == .dump } }

    var body: some View {
        DisclosureRow("Saved evidence", isExpanded: $showsEvidence) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    TextField("Snapshot name", text: $snapshotName)
                    Button("Save Snapshot") {
                        perform { try library.createSnapshot(for: card, name: snapshotName) }
                        if errorMessage == nil { snapshotName = "" }
                    }
                    .disabled(snapshotName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                HStack {
                    TextField("Dump name", text: $dumpName)
                    Button("Import Dump") { importingDump = true }
                        .disabled(dumpName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                HStack {
                    TextField("Capture name", text: $captureName)
                    Button("Import Capture") { importingCapture = true }
                        .disabled(captureName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if !dumps.isEmpty {
                    HStack {
                        Picker("Saved dump", selection: $selectedDumpID) {
                            Text("Select dump").tag(nil as UUID?)
                            ForEach(dumps) { dump in Text(dump.name).tag(dump.id as UUID?) }
                        }
                        TextField("Backup name", text: $backupName)
                        Button("Keep Backup") {
                            guard let dump = dumps.first(where: { $0.id == selectedDumpID }) else { return }
                            perform { try library.createBackup(for: card, from: dump, name: backupName) }
                            if errorMessage == nil { backupName = "" }
                        }
                        .disabled(selectedDumpID == nil || backupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    Text("These backups preserve the imported files. They have not been verified for restoring a card.")
                        .foregroundStyle(TerminalTheme.secondary)
                }
                if let errorMessage { Text(errorMessage).foregroundStyle(TerminalTheme.orange) }
                ForEach(artifacts) { artifact in
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(artifact.kind.displayName.uppercased())  \(artifact.name)")
                            Text("\(artifact.createdAt.formatted())  ·  \(artifact.byteCount) bytes")
                                .foregroundStyle(TerminalTheme.secondary)
                        }
                        Spacer()
                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([library.artifactFileURL(for: artifact)])
                        }
                    }
                }
            }
            .padding(.top, 10)
        }
        .fileImporter(isPresented: $importingDump, allowedContentTypes: [.item]) { result in
            switch result {
            case .success(let url):
                perform { try library.importDump(for: card, from: url, name: dumpName) }
                if errorMessage == nil { dumpName = "" }
            case .failure(let error): errorMessage = error.localizedDescription
            }
        }
        .fileImporter(isPresented: $importingCapture, allowedContentTypes: [.item]) { result in
            switch result {
            case .success(let url):
                perform { try library.importCapture(for: card, from: url, name: captureName) }
                if errorMessage == nil { captureName = "" }
            case .failure(let error): errorMessage = error.localizedDescription
            }
        }
        .onAppear { reload() }
        .onChange(of: card.id) { _, _ in reload() }
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
            errorMessage = nil
            reload()
        } catch { errorMessage = error.localizedDescription }
    }

    private func reload() {
        do { artifacts = try library.artifacts(for: card) }
        catch { errorMessage = error.localizedDescription }
    }
}
