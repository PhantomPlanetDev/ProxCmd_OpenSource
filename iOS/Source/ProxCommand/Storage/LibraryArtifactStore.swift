import CryptoKit
import Foundation

enum LibraryArtifactError: LocalizedError {
    case missingName
    case invalidSource
    case emptyFile
    case tooLarge
    case corrupted

    var errorDescription: String? {
        switch self {
        case .missingName: "Enter a name."
        case .invalidSource: "Select a saved dump."
        case .emptyFile: "The selected file is empty."
        case .tooLarge: "The selected file exceeds 32 MB."
        case .corrupted: "The saved file has changed or is damaged. Use the original file."
        }
    }
}

struct LibraryArtifactStore {
    let libraryRootURL: URL
    let backupRootURL: URL

    init(libraryRootURL: URL = CardLibraryStore().rootURL, backupRootURL: URL? = nil) {
        self.libraryRootURL = libraryRootURL
        self.backupRootURL = backupRootURL ?? libraryRootURL.deletingLastPathComponent()
            .appending(path: "Backups", directoryHint: .isDirectory)
    }

    func artifacts(for cardID: UUID) throws -> [LibraryArtifact] {
        let directories = [libraryRootURL.appending(path: cardID.uuidString + "/snapshots"),
                           libraryRootURL.appending(path: cardID.uuidString + "/dumps"),
                           libraryRootURL.appending(path: cardID.uuidString + "/captures"),
                           backupRootURL.appending(path: cardID.uuidString)]
        return try directories.flatMap { root in
            guard FileManager.default.fileExists(atPath: root.path) else { return [LibraryArtifact]() }
            return try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])
                .filter { try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true }
                .map { try metadata(at: $0) }
        }.sorted { $0.createdAt > $1.createdAt }
    }

    func createSnapshot(of card: SavedCard, name: String, at date: Date = Date()) throws -> LibraryArtifact {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let bytes = try encoder.encode(card)
        return try store(bytes, card: card, kind: .snapshot, name: name,
                         fileName: "snapshot.json", sourceFileName: nil,
                         sourceArtifactID: nil, date: date)
    }

    func importDump(for card: SavedCard, from source: URL, name: String,
                    at date: Date = Date()) throws -> LibraryArtifact {
        try importEvidence(for: card, from: source, name: name, kind: .dump, at: date)
    }

    func importCapture(for card: SavedCard, from source: URL, name: String,
                       at date: Date = Date()) throws -> LibraryArtifact {
        try importEvidence(for: card, from: source, name: name, kind: .capture, at: date)
    }

    private func importEvidence(for card: SavedCard, from source: URL, name: String,
                                kind: LibraryArtifactKind, at date: Date) throws -> LibraryArtifact {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let values = try source.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true else { throw LibraryArtifactError.invalidSource }
        guard let size = values.fileSize, size > 0 else { throw LibraryArtifactError.emptyFile }
        guard size <= 32 * 1024 * 1024 else { throw LibraryArtifactError.tooLarge }
        let bytes = try Data(contentsOf: source)
        let pathExtension = source.pathExtension.lowercased()
        let fileName = pathExtension.isEmpty ? "evidence.bin" : "evidence.\(pathExtension)"
        return try store(bytes, card: card, kind: kind, name: name,
                         fileName: fileName, sourceFileName: source.lastPathComponent,
                         sourceArtifactID: nil, date: date)
    }

    func createBackup(for card: SavedCard, from dump: LibraryArtifact, name: String,
                      at date: Date = Date()) throws -> LibraryArtifact {
        guard dump.cardID == card.id, dump.kind == .dump else { throw LibraryArtifactError.invalidSource }
        let bytes = try verifiedData(for: dump)
        return try store(bytes, card: card, kind: .backup, name: name,
                         fileName: dump.fileName, sourceFileName: dump.sourceFileName,
                         sourceArtifactID: dump.id, date: date)
    }

    func verifiedData(for artifact: LibraryArtifact) throws -> Data {
        let data = try Data(contentsOf: fileURL(for: artifact))
        guard data.count == artifact.byteCount, digest(data) == artifact.sha256 else {
            throw LibraryArtifactError.corrupted
        }
        return data
    }

    func fileURL(for artifact: LibraryArtifact) -> URL {
        directory(for: artifact.cardID, kind: artifact.kind, id: artifact.id)
            .appending(path: artifact.fileName)
    }

    private func store(_ bytes: Data, card: SavedCard, kind: LibraryArtifactKind,
                       name: String, fileName: String, sourceFileName: String?,
                       sourceArtifactID: UUID?, date: Date) throws -> LibraryArtifact {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { throw LibraryArtifactError.missingName }
        guard !bytes.isEmpty else { throw LibraryArtifactError.emptyFile }
        let artifact = LibraryArtifact(id: UUID(), cardID: card.id, kind: kind, name: cleanName,
                                       createdAt: date, technology: card.identity.technology,
                                       frequency: card.identity.frequency,
                                       physicalIdentifier: card.identity.identifier,
                                       sourceArtifactID: sourceArtifactID, sourceFileName: sourceFileName,
                                       fileName: fileName, byteCount: bytes.count,
                                       sha256: digest(bytes), restoreVerified: false)
        try prepareDirectories()
        let destination = directory(for: card.id, kind: kind, id: artifact.id)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try bytes.write(to: destination.appending(path: fileName), options: .atomic)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(artifact).write(to: destination.appending(path: "artifact.json"), options: .atomic)
        return artifact
    }

    private func prepareDirectories() throws {
        let base = libraryRootURL.deletingLastPathComponent()
        for name in ["Library", "Backups", "Exports", "Logs"] {
            try FileManager.default.createDirectory(at: base.appending(path: name, directoryHint: .isDirectory),
                                                    withIntermediateDirectories: true)
        }
    }

    private func metadata(at directory: URL) throws -> LibraryArtifact {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(LibraryArtifact.self, from: Data(contentsOf: directory.appending(path: "artifact.json")))
    }

    private func directory(for cardID: UUID, kind: LibraryArtifactKind, id: UUID) -> URL {
        let root: URL
        switch kind {
        case .snapshot: root = libraryRootURL.appending(path: cardID.uuidString + "/snapshots")
        case .dump: root = libraryRootURL.appending(path: cardID.uuidString + "/dumps")
        case .capture: root = libraryRootURL.appending(path: cardID.uuidString + "/captures")
        case .backup: root = backupRootURL.appending(path: cardID.uuidString)
        }
        return root.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
