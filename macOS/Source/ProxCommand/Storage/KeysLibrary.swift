import Foundation
import Observation

@MainActor
@Observable
final class KeysLibrary {
    private(set) var dictionaries: [KeyDictionary] = []
    private(set) var errorMessage: String?
    private(set) var downloadingIDs: Set<String> = []
    private let store: KeyDictionaryStore

    init(store: KeyDictionaryStore = KeyDictionaryStore()) {
        self.store = store
        reload()
    }

    func reload() {
        do {
            dictionaries = try store.load()
            errorMessage = nil
        } catch { errorMessage = error.localizedDescription }
    }

    func importUserDictionary(from url: URL, name: String, family: KeyFamily, cardID: UUID?, iclassMode: IClassKeyCheckMode? = nil) throws {
        _ = try store.importUserDictionary(from: url, name: name, family: family, cardID: cardID, iclassMode: iclassMode)
        reload()
    }

    func fileURL(for dictionary: KeyDictionary) throws -> URL {
        try store.verifiedFileURL(for: dictionary)
    }

    func dictionaries(for cardID: UUID) -> [KeyDictionary] {
        dictionaries.filter { $0.cardID == cardID }
    }

    func setEnabled(_ enabled: Bool, for dictionary: KeyDictionary) throws {
        try store.setEnabled(enabled, for: dictionary.id)
        reload()
    }

    func delete(_ dictionary: KeyDictionary) throws {
        try store.delete(dictionary)
        reload()
    }

    func additionalCandidateLists() throws -> [String] {
        try store.additionalCandidateLists()
    }

    func isDownloaded(_ source: CuratedDictionary) -> Bool {
        dictionaries.contains { $0.origin == .trustedDownload &&
            $0.sourceURL == source.sourceURL.absoluteString && $0.sha256 == source.sha256 }
    }

    func download(_ source: CuratedDictionary,
                  fetch: (URL) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(from: $0) }) async {
        guard !downloadingIDs.contains(source.id), !isDownloaded(source) else { return }
        downloadingIDs.insert(source.id)
        defer { downloadingIDs.remove(source.id) }
        do {
            let (data, response) = try await fetch(source.sourceURL)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  data.count <= 10 * 1024 * 1024 else { throw KeyDictionaryStoreError.corrupted }
            _ = try store.importTrustedDictionary(data: data, name: source.name,
                                                  family: source.family, sourceURL: source.sourceURL,
                                                  expectedSHA256: source.sha256)
            reload()
        } catch { errorMessage = error.localizedDescription }
    }

    @discardableResult
    func saveMatchedIClassKey(_ key: String, csn: String, source: KeyDictionary,
                              cardID: UUID?) throws -> KeyDictionary {
        let dictionary = try store.saveMatchedIClassKey(key, csn: csn, source: source, cardID: cardID)
        reload()
        return dictionary
    }
}
