import Foundation

struct SecurityCheckHistoryStore {
    static let keychainService = "dev.singhsoftware.proxcmd.community.security-check-output"
    let rootURL: URL
    let secrets: any KeySecretStore

    init(rootURL: URL? = nil, secrets: (any KeySecretStore)? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.rootURL = rootURL ?? support.appending(path: "ProxCmdCommunity/Keys/Checks", directoryHint: .isDirectory)
        self.secrets = secrets ?? KeychainKeySecretStore(service: Self.keychainService)
    }

    func save(_ result: SecurityCheckResult, cardID: UUID?, matchedKeyDictionaryID: UUID?,
              at date: Date = Date()) throws -> SecurityCheckRecord {
        let outcome: String
        switch result.outcome {
        case .matched: outcome = "Matched"
        case .noMatch: outcome = "No match"
        case .unknown: outcome = "Unknown"
        case .cardChanged: outcome = "Card changed"
        }
        let record = SecurityCheckRecord(id: UUID(), createdAt: date, csn: result.csn,
                                         cardID: cardID, dictionaryID: result.dictionaryID,
                                         dictionaryHash: result.dictionaryHash, outcome: outcome,
                                         matchedKeyDictionaryID: matchedKeyDictionaryID, iclassMode: result.iclassMode)
        let directory = rootURL.appending(path: record.id.uuidString, directoryHint: .isDirectory)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let recordURL = directory.appending(path: "check.json")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            try secrets.save(Data(result.rawOutput.utf8), for: record.id)
            try encoder.encode(record).write(to: recordURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: recordURL.path)
        } catch {
            try? secrets.delete(for: record.id)
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        return record
    }

    func rawOutput(for record: SecurityCheckRecord) throws -> String {
        do {
            return String(decoding: try secrets.load(for: record.id), as: UTF8.self)
        } catch KeySecretStoreError.missing {
            let legacy = rootURL.appending(path: record.id.uuidString + "/raw-output.txt")
            return try String(contentsOf: legacy, encoding: .utf8)
        }
    }

    func load() throws -> [SecurityCheckRecord] {
        guard FileManager.default.fileExists(atPath: rootURL.path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return try FileManager.default.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: [.isDirectoryKey])
            .filter { try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true }
            .map { try decoder.decode(SecurityCheckRecord.self, from: Data(contentsOf: $0.appending(path: "check.json"))) }
            .sorted { $0.createdAt > $1.createdAt }
    }
}
