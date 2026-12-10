import CryptoKit
import Foundation

struct NamedT5577Backup: Codable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let createdAt: Date
    let physicalIdentifier: String
    let configuration: String
    let chipType: String
    let cardID: UUID?
    let sha256: String
}

enum NamedT5577BackupError: LocalizedError {
    case missingName
    case corrupt
    case incompatibleTarget

    var errorDescription: String? {
        switch self {
        case .missingName: "Enter a backup name."
        case .corrupt: "The saved backup failed integrity verification."
        case .incompatibleTarget: "The detected target does not match this backup."
        }
    }
}

struct NamedT5577BackupStore {
    let root: URL

    nonisolated init(root: URL? = nil) {
        self.root = root ?? CardLibraryStore().rootURL.deletingLastPathComponent()
            .appending(path: "Backups/Named T5577")
    }

    static func defaultName(cardName: String?, at date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return (cardName?.isEmpty == false ? cardName! : "T55x7 Backup") + " — " + formatter.string(from: date)
    }

    func save(snapshot: T5577Snapshot, name: String, cardID: UUID? = nil,
              at date: Date = Date()) throws -> NamedT5577Backup {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw NamedT5577BackupError.missingName }
        let bytes = snapshot.backupData
        guard bytes.count == 48, snapshot.configuration != "00000000" else {
            throw NamedT5577BackupError.corrupt
        }
        let backup = NamedT5577Backup(id: UUID(), name: clean, createdAt: date,
                                       physicalIdentifier: snapshot.identity.identifier,
                                       configuration: snapshot.configuration, chipType: snapshot.chipType,
                                       cardID: cardID, sha256: digest(bytes))
        let directory = root.appending(path: backup.id.uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try bytes.write(to: directory.appending(path: "backup.bin"), options: .atomic)
        try snapshot.rawOutput.write(to: directory.appending(path: "read-output.txt"), atomically: true, encoding: .utf8)
        try JSONEncoder().encode(backup).write(to: directory.appending(path: "backup.json"), options: .atomic)
        return backup
    }

    func load() throws -> [NamedT5577Backup] {
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])
            .filter { UUID(uuidString: $0.lastPathComponent) != nil }
            .map { try JSONDecoder().decode(NamedT5577Backup.self,
                                            from: Data(contentsOf: $0.appending(path: "backup.json"))) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    func verifiedData(for backup: NamedT5577Backup) throws -> Data {
        let bytes = try Data(contentsOf: root.appending(path: backup.id.uuidString + "/backup.bin"))
        guard bytes.count == 48, digest(bytes) == backup.sha256 else { throw NamedT5577BackupError.corrupt }
        return bytes
    }

    func compatible(_ backup: NamedT5577Backup, with snapshot: T5577Snapshot) throws -> Bool {
        _ = try verifiedData(for: backup)
        return snapshot.chipType == backup.chipType &&
            snapshot.identity.identifier == backup.physicalIdentifier &&
            snapshot.configuration != "00000000"
    }

    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
