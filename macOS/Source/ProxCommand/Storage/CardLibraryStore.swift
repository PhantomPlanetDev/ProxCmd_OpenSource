import Foundation

struct CardLibraryStore {
    let rootURL: URL
    private let legacyRootURL: URL?

    nonisolated init(rootURL: URL? = nil, legacyRootURL: URL? = nil) {
        if let rootURL {
            self.rootURL = rootURL
            self.legacyRootURL = legacyRootURL
        } else {
            let applicationSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            let applicationRoot = applicationSupport.appending(path: "ProxCmdCommunity", directoryHint: .isDirectory)
            self.rootURL = applicationRoot.appending(path: "Library", directoryHint: .isDirectory)
            self.legacyRootURL = applicationRoot.appending(path: "Cards", directoryHint: .isDirectory)
        }
    }

    func load() throws -> [SavedCard] {
        try migrateLegacyRecords()
        guard FileManager.default.fileExists(atPath: rootURL.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ).compactMap { directory in
            guard try directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true,
                  UUID(uuidString: directory.lastPathComponent) != nil,
                  FileManager.default.fileExists(atPath: directory.appending(path: "card.json").path) else {
                return nil
            }
            return try loadCard(from: directory)
        }.sorted { $0.lastSeenAt > $1.lastSeenAt }
    }

    func save(_ card: SavedCard) throws {
        try migrateLegacyRecords()
        let saved = try load()
        let name = Self.normalizedName(card.name)
        guard !name.isEmpty else { throw CardLibraryError.missingName }
        guard !saved.contains(where: { $0.id != card.id && Self.normalizedName($0.name) == name }) else {
            throw CardLibraryError.duplicateName
        }
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let directory = rootURL.appending(path: card.id.uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let metadata = Metadata(card: card)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(metadata).write(to: directory.appending(path: "card.json"), options: .atomic)
        try card.scanRawOutput.write(to: directory.appending(path: "scan-output.txt"), atomically: true, encoding: .utf8)
        try card.readRawOutput.write(to: directory.appending(path: "read-output.txt"), atomically: true, encoding: .utf8)
    }

    func discardNewRecord(_ id: UUID) throws {
        let directory = rootURL.appending(path: id.uuidString, directoryHint: .isDirectory)
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private static func normalizedName(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined(separator: " ").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    private func migrateLegacyRecords() throws {
        guard let legacyRootURL, FileManager.default.fileExists(atPath: legacyRootURL.path) else { return }
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        for directory in try FileManager.default.contentsOfDirectory(at: legacyRootURL, includingPropertiesForKeys: [.isDirectoryKey]) {
            guard try directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { continue }
            let destination = rootURL.appending(path: directory.lastPathComponent, directoryHint: .isDirectory)
            guard !FileManager.default.fileExists(atPath: destination.path) else { continue }
            try FileManager.default.moveItem(at: directory, to: destination)
        }
    }

    private func loadCard(from directory: URL) throws -> SavedCard {
        let data = try Data(contentsOf: directory.appending(path: "card.json"))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let metadata = try decoder.decode(Metadata.self, from: data)
        let scanRawOutput = try String(contentsOf: directory.appending(path: "scan-output.txt"), encoding: .utf8)
        let readRawOutput = try String(contentsOf: directory.appending(path: "read-output.txt"), encoding: .utf8)
        return metadata.card(scanRawOutput: scanRawOutput, readRawOutput: readRawOutput)
    }
}

private struct Metadata: Codable {
    let id: UUID
    let name: String
    let formFactor: String?
    let isFavorite: Bool?
    let identity: PhysicalCardIdentity
    let readInformation: IClassCardInfo?
    let basicReadInformation: BasicCardInfo?
    let hidReadInformation: HIDProxCardInfo?
    let createdAt: Date
    let lastSeenAt: Date
    let provenance: [DeviceProvenanceEvent]?

    init(card: SavedCard) {
        id = card.id
        name = card.name
        formFactor = card.formFactor
        isFavorite = card.isFavorite
        identity = card.identity
        readInformation = card.readInformation.map {
            var information = $0
            information = IClassCardInfo(
                technology: information.technology,
                csn: information.csn,
                configuration: information.configuration,
                epurse: information.epurse,
                applicationIssuerArea: information.applicationIssuerArea,
                applicationMode: information.applicationMode,
                securityState: information.securityState,
                memory: information.memory,
                credential: information.credential,
                cardType: information.cardType,
                chip: information.chip,
                debitKeyState: information.debitKeyState,
                creditKeyState: information.creditKeyState,
                reportedAA1Key: information.reportedAA1Key,
                reportedAA2Key: information.reportedAA2Key,
                decodedCredentials: information.decodedCredentials,
                rawOutput: ""
            )
            return information
        }
        basicReadInformation = card.basicReadInformation.map {
            BasicCardInfo(technology: $0.technology, identifier: $0.identifier,
                          identifierLabel: $0.identifierLabel, frequency: $0.frequency,
                          atqa: $0.atqa, sak: $0.sak, clock: $0.clock, rawOutput: "")
        }
        hidReadInformation = card.hidReadInformation.map {
            HIDProxCardInfo(technology: $0.technology, physicalTrace: $0.physicalTrace,
                            chipType: $0.chipType, modulation: $0.modulation, bitRate: $0.bitRate,
                            observedCredential: $0.observedCredential,
                            credentialCandidates: $0.credentialCandidates,
                            configuration: $0.configuration, page0: $0.page0, page1: $0.page1,
                            rawOutput: "")
        }
        createdAt = card.createdAt
        lastSeenAt = card.lastSeenAt
        provenance = card.provenance
    }

    func card(scanRawOutput: String, readRawOutput: String) -> SavedCard {
        var information = readInformation
        var basicInformation = basicReadInformation
        var hidInformation = hidReadInformation
        if let stored = hidInformation {
            hidInformation = HIDProxCardInfo(technology: stored.technology, physicalTrace: stored.physicalTrace,
                                             chipType: stored.chipType, modulation: stored.modulation,
                                             bitRate: stored.bitRate, observedCredential: stored.observedCredential,
                                             credentialCandidates: stored.credentialCandidates,
                                             configuration: stored.configuration, page0: stored.page0,
                                             page1: stored.page1, rawOutput: readRawOutput)
        }
        if let stored = basicInformation {
            basicInformation = BasicCardInfo(technology: stored.technology, identifier: stored.identifier,
                                             identifierLabel: stored.identifierLabel, frequency: stored.frequency,
                                             atqa: stored.atqa, sak: stored.sak, clock: stored.clock,
                                             rawOutput: readRawOutput)
        }
        if let stored = information {
            information = IClassCardInfo(
                technology: stored.technology,
                csn: stored.csn,
                configuration: stored.configuration,
                epurse: stored.epurse,
                applicationIssuerArea: stored.applicationIssuerArea,
                applicationMode: stored.applicationMode,
                securityState: stored.securityState,
                memory: stored.memory,
                credential: stored.credential,
                cardType: stored.cardType,
                chip: stored.chip,
                debitKeyState: stored.debitKeyState,
                creditKeyState: stored.creditKeyState,
                reportedAA1Key: stored.reportedAA1Key,
                reportedAA2Key: stored.reportedAA2Key,
                decodedCredentials: stored.decodedCredentials,
                rawOutput: readRawOutput
            )
        }
        return SavedCard(id: id, name: name, formFactor: formFactor, isFavorite: isFavorite ?? false, identity: identity,
                         readInformation: information, basicReadInformation: basicInformation,
                         hidReadInformation: hidInformation,
                         scanRawOutput: scanRawOutput, readRawOutput: readRawOutput,
                         createdAt: createdAt, lastSeenAt: lastSeenAt, provenance: provenance)
    }
}
