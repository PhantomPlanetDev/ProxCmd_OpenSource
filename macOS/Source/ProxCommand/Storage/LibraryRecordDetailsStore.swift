import Foundation

struct LibraryRecordDetailsStore {
    let libraryRootURL: URL

    init(libraryRootURL: URL = CardLibraryStore().rootURL) {
        self.libraryRootURL = libraryRootURL
    }

    func load(for cardID: UUID) throws -> LibraryRecordDetails {
        let file = fileURL(for: cardID)
        guard FileManager.default.fileExists(atPath: file.path) else { return LibraryRecordDetails() }
        return try JSONDecoder().decode(LibraryRecordDetails.self, from: Data(contentsOf: file))
    }

    func save(_ details: LibraryRecordDetails, for cardID: UUID) throws {
        let file = fileURL(for: cardID)
        guard FileManager.default.fileExists(atPath: file.deletingLastPathComponent().appending(path: "card.json").path) else {
            throw LibraryArtifactError.invalidSource
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(details).write(to: file, options: .atomic)
    }

    private func fileURL(for cardID: UUID) -> URL {
        libraryRootURL.appending(path: cardID.uuidString + "/details.json")
    }
}
