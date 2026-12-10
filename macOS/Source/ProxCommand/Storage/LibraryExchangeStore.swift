import Foundation

enum LibraryExchangeError: LocalizedError {
    case unsupportedVersion
    case incompleteIdentity
    case conflictingRead
    case duplicateIdentity
    case tooLarge

    var errorDescription: String? {
        switch self {
        case .unsupportedVersion: "This Library record version is not supported."
        case .incompleteIdentity: "The record has no verified card identifier and cannot be imported."
        case .conflictingRead: "The read information belongs to a different card. Check the file before importing."
        case .duplicateIdentity: "This physical item is already in the Library."
        case .tooLarge: "The selected record exceeds 4 MB."
        }
    }
}

struct LibraryExchangeDocument: Codable {
    let schemaVersion: Int
    let card: SavedCard
}

struct LibraryExchangeStore {
    func preview(_ source: URL) throws -> SavedCard {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size <= 4 * 1024 * 1024 else {
            throw LibraryExchangeError.tooLarge
        }
        let document = try JSONDecoder().decode(LibraryExchangeDocument.self, from: Data(contentsOf: source))
        guard document.schemaVersion == 1 else { throw LibraryExchangeError.unsupportedVersion }
        return try validated(document.card)
    }

    func validated(_ card: SavedCard) throws -> SavedCard {
        guard !card.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !card.identity.technology.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !card.identity.identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LibraryExchangeError.incompleteIdentity
        }
        if let info = card.readInformation, info.csn != card.identity.identifier {
            throw LibraryExchangeError.conflictingRead
        }
        if let info = card.basicReadInformation,
           info.identifier != card.identity.identifier || info.frequency != card.identity.frequency ||
           info.technology != card.identity.technology {
            throw LibraryExchangeError.conflictingRead
        }
        if let info = card.hidReadInformation,
           card.identity.technology != "T5577" ||
           card.identity.frequency != .lf ||
           card.identity.identifier != info.physicalTrace {
            throw LibraryExchangeError.conflictingRead
        }
        return card
    }

    func export(_ card: SavedCard, to destination: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(LibraryExchangeDocument(schemaVersion: 1, card: card))
            .write(to: destination, options: .atomic)
    }
}
