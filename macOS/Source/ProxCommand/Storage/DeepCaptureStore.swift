import Foundation

struct DeepCaptureStore {
    let libraryRootURL: URL

    init(libraryRootURL: URL = CardLibraryStore().rootURL) {
        self.libraryRootURL = libraryRootURL
    }

    func save(_ capture: DeepCapture, for card: SavedCard) throws {
        guard capture.technology == card.identity.technology,
              capture.physicalIdentifier == card.identity.identifier,
              !capture.regions.isEmpty,
              capture.regions.allSatisfy({ $0.address >= 0 && $0.bytes.count == 8 }),
              Set(capture.regions.map(\.address)).count == capture.regions.count else {
            throw LibraryArtifactError.invalidSource
        }
        let directory = root(for: card.id).appending(path: capture.id.uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = capture.imageData {
            try data.write(to: directory.appending(path: "dump.bin"), options: .atomic)
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(capture).write(to: directory.appending(path: "capture.json"), options: .atomic)
        try capture.rawOutput.write(to: directory.appending(path: "raw-output.txt"), atomically: true, encoding: .utf8)
    }

    func load(for card: SavedCard) throws -> [DeepCapture] {
        let directory = root(for: card.id)
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey])
            .filter { try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true }
            .map { folder in
                let capture = try decoder.decode(DeepCapture.self,
                    from: Data(contentsOf: folder.appending(path: "capture.json")))
                let raw = try String(contentsOf: folder.appending(path: "raw-output.txt"), encoding: .utf8)
                guard capture.rawOutput == raw,
                      capture.technology == card.identity.technology,
                      capture.physicalIdentifier == card.identity.identifier,
                      !capture.regions.isEmpty,
                      capture.regions.allSatisfy({ $0.address >= 0 && $0.bytes.count == 8 }),
                      Set(capture.regions.map(\.address)).count == capture.regions.count else {
                    throw LibraryArtifactError.corrupted
                }
                return capture
            }
            .sorted { $0.timestamp > $1.timestamp }
    }

    private func root(for cardID: UUID) -> URL {
        libraryRootURL.appending(path: cardID.uuidString + "/deep-data", directoryHint: .isDirectory)
    }
}
