import CryptoKit
import Foundation

enum KeyDictionaryStoreError: LocalizedError {
    case missingName
    case tooLarge
    case corrupted
    case notRemovable

    var errorDescription: String? {
        switch self {
        case .notRemovable: "Only user imports and downloaded copies can be removed."
        case .missingName: "Enter a dictionary name."
        case .tooLarge: "The dictionary exceeds 10 MB."
        case .corrupted: "The dictionary is damaged, changed or incompatible. Import a valid file again."
        }
    }
}

struct KeyDictionaryStore {
    let rootURL: URL
    let baselineURL: URL?

    nonisolated init(rootURL: URL? = nil, baselineURL: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.rootURL = rootURL ?? support.appending(path: "ProxCmdCommunity/Keys", directoryHint: .isDirectory)
        self.baselineURL = baselineURL ?? ClientLocation.bundledURL?.deletingLastPathComponent()
            .appending(path: "dictionaries", directoryHint: .isDirectory)
    }

    func load() throws -> [KeyDictionary] {
        let bundled = try bundledDefaults()
        guard FileManager.default.fileExists(atPath: rootURL.path) else { return bundled }
        let managed = try ["User", "Trusted", "Recovered", "DeviceLocal"].flatMap { folder in
            let directory = rootURL.appending(path: folder, directoryHint: .isDirectory)
            guard FileManager.default.fileExists(atPath: directory.path) else { return [KeyDictionary]() }
            return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey])
                .filter { try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true }
                .map { try loadMetadata(from: $0) }
        }
        let disabled = try disabledIDs()
        return (bundled + managed.sorted { $0.createdAt > $1.createdAt }).map { dictionary in
            var updated = dictionary
            updated.enabled = !disabled.contains(dictionary.id)
            return updated
        }
    }

    func setEnabled(_ enabled: Bool, for id: UUID) throws {
        var disabled = try disabledIDs()
        if enabled { disabled.remove(id) } else { disabled.insert(id) }
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        try JSONEncoder().encode(disabled).write(to: rootURL.appending(path: "disabled.json"), options: .atomic)
    }

    func delete(_ dictionary: KeyDictionary) throws {
        guard dictionary.canRemoveLocalCopy else { throw KeyDictionaryStoreError.notRemovable }
        let destination = directory(for: dictionary).standardizedFileURL
        let expectedRoot = rootURL.resolvingSymlinksInPath().standardizedFileURL
        let folder = dictionary.origin == .user ? "User" : "Trusted"
        let expected = expectedRoot.appending(path: folder + "/" + dictionary.id.uuidString)
        guard destination.resolvingSymlinksInPath().path == expected.path,
              destination.standardizedFileURL.path.hasPrefix(rootURL.standardizedFileURL.path + "/"),
              try loadMetadata(from: destination).id == dictionary.id else {
            throw KeyDictionaryStoreError.corrupted
        }
        try FileManager.default.removeItem(at: destination)
    }

    func additionalCandidateLists() throws -> [String] {
        guard let baselineURL else { return [] }
        let modeled = Set(try bundledDefaults().map(\.fileName))
        guard FileManager.default.fileExists(atPath: baselineURL.path) else { return [] }
        let properties: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
        guard let files = FileManager.default.enumerator(at: baselineURL,
            includingPropertiesForKeys: properties, options: [.skipsHiddenFiles]) else { return [] }
        var names: [String] = []
        for case let url as URL in files {
            let values = try url.resourceValues(forKeys: Set(properties))
            if values.isSymbolicLink == true { files.skipDescendants(); continue }
            guard url.pathExtension == "dic", values.isRegularFile == true else { continue }
            let name = String(url.path.dropFirst(baselineURL.path.count + 1))
            if !modeled.contains(name) { names.append(name) }
        }
        return names.sorted()
    }

    func importUserDictionary(from source: URL, name: String, family: KeyFamily,
                              cardID: UUID? = nil, at date: Date = Date(), iclassMode: IClassKeyCheckMode? = nil) throws -> KeyDictionary {
        guard iclassMode == nil || family == .iclass else { throw KeyDictionaryStoreError.corrupted }
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { throw KeyDictionaryStoreError.missingName }
        let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 10 * 1024 * 1024 else { throw KeyDictionaryStoreError.tooLarge }
        let data = try Data(contentsOf: source)
        let validation = try KeyDictionaryParser.analyze(data, family: family)
        let count = try KeyDictionaryParser.countKeys(in: data, family: family)
        var dictionary = KeyDictionary(id: UUID(), name: cleanName, family: family, origin: .user,
                                       version: nil, upstreamRevision: nil, sha256: digest(data),
                                       keyCount: count, fileName: "keys.dic", cardID: cardID,
                                       deviceIdentifier: nil, createdAt: date)
        dictionary.invalidLineCount = validation.invalidLineCount
        dictionary.duplicateKeyCount = validation.duplicateKeyCount
        dictionary.enabled = true
        dictionary.iclassMode = iclassMode
        try save(dictionary, data: data)
        return dictionary
    }

    func importTrustedDictionary(data: Data, name: String, family: KeyFamily,
                                 sourceURL: URL, expectedSHA256: String,
                                 at date: Date = .now) throws -> KeyDictionary {
        guard digest(data) == expectedSHA256 else { throw KeyDictionaryStoreError.corrupted }
        let validation = try KeyDictionaryParser.analyze(data, family: family)
        let count = try KeyDictionaryParser.countKeys(in: data, family: family)
        var dictionary = KeyDictionary(id: UUID(), name: name, family: family,
                                       origin: .trustedDownload, version: "v4.23346",
                                       upstreamRevision: "dc0110c29d320e04b37ea436ee2924901407ae72",
                                       sha256: expectedSHA256, keyCount: count, fileName: "keys.dic",
                                       cardID: nil, deviceIdentifier: nil, createdAt: date)
        dictionary.sourceURL = sourceURL.absoluteString
        if family == .iclass { dictionary.iclassMode = dictionary.checkMode }
        dictionary.invalidLineCount = validation.invalidLineCount
        dictionary.duplicateKeyCount = validation.duplicateKeyCount
        dictionary.enabled = true
        try save(dictionary, data: data)
        return dictionary
    }

    func saveMatchedIClassKey(_ key: String, csn: String, source: KeyDictionary,
                              cardID: UUID?, at date: Date = Date()) throws -> KeyDictionary {
        let data = Data((key.uppercased() + "\n").utf8)
        let csnPattern = #"^(?:[0-9A-Fa-f]{2} ){7}[0-9A-Fa-f]{2}$"#
        guard try KeyDictionaryParser.countKeys(in: data, family: .iclass) == 1,
              csn.range(of: csnPattern, options: .regularExpression) != nil,
              source.family == .iclass else { throw KeyDictionaryStoreError.corrupted }
        var dictionary = KeyDictionary(id: UUID(), name: "Matched iCLASS key", family: .iclass,
                                       origin: .recovered, version: source.version,
                                       upstreamRevision: source.upstreamRevision,
                                       sha256: digest(data), keyCount: 1, fileName: "keys.dic",
                                       cardID: cardID, deviceIdentifier: nil, createdAt: date)
        dictionary.iclassMode = source.checkMode
        dictionary.sourceCSN = csn
        dictionary.sourceDictionaryID = source.id
        try save(dictionary, data: data)
        return dictionary
    }

    func verifiedFileURL(for dictionary: KeyDictionary) throws -> URL {
        let url: URL
        if dictionary.origin == .bundledDefault {
            guard let baselineURL else { throw KeyDictionaryStoreError.corrupted }
            url = baselineURL.appending(path: dictionary.fileName)
        } else {
            url = directory(for: dictionary).appending(path: dictionary.fileName)
        }
        let data = try Data(contentsOf: url)
        guard digest(data) == dictionary.sha256,
              (try? KeyDictionaryParser.countKeys(in: data, family: dictionary.family)) == dictionary.keyCount else {
            throw KeyDictionaryStoreError.corrupted
        }
        return url
    }

    private func bundledDefaults() throws -> [KeyDictionary] {
        guard let baselineURL, FileManager.default.fileExists(atPath: baselineURL.path) else { return [] }
        let catalog: [(String, KeyFamily, String)] = [
            ("iclass_default_keys.dic", .iclass, "iCLASS defaults"),
            ("mfc_default_keys.dic", .mifareClassic, "MIFARE Classic defaults"),
            ("mfp_default_keys.dic", .mifarePlus, "MIFARE Plus defaults"),
            ("mfulc_default_keys.dic", .ultralightC, "Ultralight C defaults"),
            ("mfulaes_hw1.dic", .ultralightAES, "Ultralight AES defaults"),
            ("mfdes_default_keys.dic", .desfire, "DESFire defaults"),
            ("t55xx_default_pwds.dic", .t55xx, "T55xx defaults")
        ]
        return try catalog.map { fileName, family, name in
            let data = try Data(contentsOf: baselineURL.appending(path: fileName))
            let validation = try KeyDictionaryParser.analyze(data, family: family)
            var dictionary = KeyDictionary(id: stableID(for: fileName), name: name, family: family,
                                           origin: .bundledDefault, version: "v4.23346",
                                           upstreamRevision: "dc0110c29d320e04b37ea436ee2924901407ae72",
                                           sha256: digest(data),
                                           keyCount: try KeyDictionaryParser.countKeys(in: data, family: family),
                                           fileName: fileName, cardID: nil, deviceIdentifier: nil,
                                           createdAt: Date(timeIntervalSince1970: 0))
            dictionary.invalidLineCount = validation.invalidLineCount
            dictionary.duplicateKeyCount = validation.duplicateKeyCount
            dictionary.enabled = true
            return dictionary
        }
    }

    private func save(_ dictionary: KeyDictionary, data: Data) throws {
        let destination = directory(for: dictionary)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: destination.path)
        let file = destination.appending(path: dictionary.fileName)
        try data.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let metadata = destination.appending(path: "dictionary.json")
        try encoder.encode(dictionary).write(to: metadata, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: metadata.path)
    }

    private func loadMetadata(from directory: URL) throws -> KeyDictionary {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let item = try decoder.decode(KeyDictionary.self, from: Data(contentsOf: directory.appending(path: "dictionary.json")))
        guard item.id.uuidString == directory.lastPathComponent,
              item.origin != .bundledDefault,
              self.directory(for: item).standardizedFileURL == directory.standardizedFileURL,
              item.fileName == "keys.dic" else { throw KeyDictionaryStoreError.corrupted }
        _ = try verifiedFileURL(for: item)
        return item
    }

    private func directory(for dictionary: KeyDictionary) -> URL {
        let folder: String
        switch dictionary.origin {
        case .bundledDefault: folder = "Bundled"
        case .user: folder = "User"
        case .trustedDownload: folder = "Trusted"
        case .recovered: folder = "Recovered"
        case .deviceLocal: folder = "DeviceLocal"
        }
        return rootURL.appending(path: folder + "/" + dictionary.id.uuidString, directoryHint: .isDirectory)
    }

    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func stableID(for name: String) -> UUID {
        let bytes = Array(SHA256.hash(data: Data(name.utf8)))
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    private func disabledIDs() throws -> Set<UUID> {
        let file = rootURL.appending(path: "disabled.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try JSONDecoder().decode(Set<UUID>.self, from: Data(contentsOf: file))
    }
}
