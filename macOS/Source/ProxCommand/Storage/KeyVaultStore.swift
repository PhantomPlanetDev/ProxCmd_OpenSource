import Foundation

enum KeyVaultStoreError: LocalizedError {
    case invalidKey
    case missingEntry
    case duplicateEntry

    var errorDescription: String? {
        switch self {
        case .invalidKey: "The key does not match the selected technology."
        case .missingEntry: "The key is no longer available."
        case .duplicateEntry: "This key entry already exists."
        }
    }
}

struct KeyVaultStore {
    let fileURL: URL
    let secrets: any KeySecretStore

    init(fileURL: URL? = nil, secrets: any KeySecretStore = KeychainKeySecretStore()) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.fileURL = fileURL ?? support.appending(path: "ProxCmdCommunity/Keys/Vault/keys.json")
        self.secrets = secrets
    }

    func load() throws -> [KeyVaultEntry] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([KeyVaultEntry].self, from: Data(contentsOf: fileURL))
    }

    func save(_ entry: KeyVaultEntry, secret: Data) throws {
        guard secret.count == entry.keyByteCount,
              entry.technology.allowedKeyByteCounts.contains(secret.count) else {
            throw KeyVaultStoreError.invalidKey
        }
        var entries = try load()
        guard !entries.contains(where: { $0.id == entry.id }) else { throw KeyVaultStoreError.duplicateEntry }
        try secrets.save(secret, for: entry.id)
        entries.append(entry)
        do { try persist(entries) }
        catch {
            try? secrets.delete(for: entry.id)
            throw error
        }
    }

    func secret(for entry: KeyVaultEntry) throws -> Data {
        guard try load().contains(where: { $0.id == entry.id }) else { throw KeyVaultStoreError.missingEntry }
        return try secrets.load(for: entry.id)
    }

    func delete(_ entry: KeyVaultEntry) throws {
        var entries = try load()
        guard entries.contains(where: { $0.id == entry.id }) else { throw KeyVaultStoreError.missingEntry }
        let existingSecret = try secrets.load(for: entry.id)
        entries.removeAll { $0.id == entry.id }
        try persist(entries)
        do { try secrets.delete(for: entry.id) }
        catch {
            try? persist(try load() + [entry])
            try? secrets.save(existingSecret, for: entry.id)
            throw error
        }
    }

    private func persist(_ entries: [KeyVaultEntry]) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(entries).write(to: fileURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
