import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct LibraryArtifactStoreTests {
    private func card() -> SavedCard {
        SavedCard(id: UUID(), name: "Fob", formFactor: "Fob",
                  identity: PhysicalCardIdentity(technology: "EM410x", frequency: .lf, identifier: "0102030405"),
                  readInformation: nil, scanRawOutput: "scan evidence", readRawOutput: "read evidence",
                  createdAt: Date(timeIntervalSince1970: 1_000), lastSeenAt: Date(timeIntervalSince1970: 2_000))
    }

    @Test func snapshotsDumpsAndBackupsRemainDistinctPortableFiles() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "Artifacts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryArtifactStore(libraryRootURL: root.appending(path: "Library"),
                                         backupRootURL: root.appending(path: "Backups"))
        let card = card()
        let snapshot = try store.createSnapshot(of: card, name: "Before inspection")
        let original = root.appending(path: "source.bin")
        let bytes = Data([0, 1, 2, 3, 255])
        try bytes.write(to: original)
        let dump = try store.importDump(for: card, from: original, name: "Imported memory")
        let capture = try store.importCapture(for: card, from: original, name: "RF trace")
        let backup = try store.createBackup(for: card, from: dump, name: "Reference copy")
        let artifacts = try store.artifacts(for: card.id)
        #expect(Set(artifacts.map(\.id)) == Set([snapshot.id, dump.id, capture.id, backup.id]))
        #expect(backup.sourceArtifactID == dump.id)
        #expect(backup.sha256 == dump.sha256)
        #expect(!backup.restoreVerified)
        #expect(try store.verifiedData(for: dump) == bytes)
        #expect(try store.verifiedData(for: backup) == bytes)
        #expect(try store.verifiedData(for: capture) == bytes)
        #expect(throws: LibraryArtifactError.self) {
            try store.createBackup(for: card, from: capture, name: "Invalid")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(SavedCard.self, from: store.verifiedData(for: snapshot))
        #expect(decoded == card)
        #expect(store.fileURL(for: snapshot).path.contains("/Library/"))
        #expect(store.fileURL(for: backup).path.contains("/Backups/"))
        #expect(FileManager.default.fileExists(atPath: root.appending(path: "Exports").path))
        #expect(FileManager.default.fileExists(atPath: root.appending(path: "Logs").path))
        #expect(try FileManager.default.contentsOfDirectory(at: store.fileURL(for: dump).deletingLastPathComponent(), includingPropertiesForKeys: nil)
            .contains(where: { $0.lastPathComponent == "artifact.json" }))
    }

    @Test func corruptEvidenceCannotBecomeBackup() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "Artifacts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryArtifactStore(libraryRootURL: root.appending(path: "Library"),
                                         backupRootURL: root.appending(path: "Backups"))
        let card = card()
        let source = root.appending(path: "source.bin")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: source)
        let dump = try store.importDump(for: card, from: source, name: "Original")
        try Data([9, 9, 9]).write(to: store.fileURL(for: dump))
        #expect(throws: LibraryArtifactError.self) {
            try store.createBackup(for: card, from: dump, name: "Backup")
        }
        #expect(try store.artifacts(for: card.id).count == 1)
    }
}
