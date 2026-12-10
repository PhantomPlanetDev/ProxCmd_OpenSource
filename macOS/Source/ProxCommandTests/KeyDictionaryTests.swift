import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct KeyDictionaryTests {
    @Test func bundledBaselineMatchesKnownIcemanFormats() throws {
        let client = try #require(ClientLocation.bundledURL)
        let baseline = client.deletingLastPathComponent().appending(path: "dictionaries")
        let store = KeyDictionaryStore(rootURL: FileManager.default.temporaryDirectory
            .appending(path: "KeysUnused-\(UUID().uuidString)"), baselineURL: baseline)
        let items = try store.load()
        #expect(items.count == 7)
        #expect(items.allSatisfy { $0.origin == .bundledDefault &&
            $0.upstreamRevision == "dc0110c29d320e04b37ea436ee2924901407ae72" })
        #expect(items.allSatisfy { $0.keyCount > 0 })
        for item in items { #expect(FileManager.default.fileExists(atPath: try store.verifiedFileURL(for: item).path)) }
    }

    @Test func userImportRetainsExactDictionaryWithProvenanceAndCardLink() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "Keys-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appending(path: "source.dic")
        let text = "# custom\nAABBCCDDEEFF0011 # key\n1122334455667788\n"
        try text.write(to: source, atomically: true, encoding: .utf8)
        let store = KeyDictionaryStore(rootURL: root.appending(path: "Managed"),
                                       baselineURL: root.appending(path: "None"))
        let cardID = UUID()
        let item = try store.importUserDictionary(from: source, name: "My iCLASS keys", family: .iclass,
                                                  cardID: cardID, at: Date(timeIntervalSince1970: 1_000))
        #expect(item.origin == .user)
        #expect(item.cardID == cardID)
        #expect(item.keyCount == 2)
        #expect(item.sha256.count == 64)
        let reopened = try store.load()
        #expect(reopened == [item])
        let url = try store.verifiedFileURL(for: item)
        #expect(try String(contentsOf: url, encoding: .utf8) == text)
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(permissions == 0o600)
    }

    @Test func malformedOrCorruptedDictionaryIsRejected() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "Keys-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appending(path: "source.dic")
        let store = KeyDictionaryStore(rootURL: root.appending(path: "Managed"),
                                       baselineURL: root.appending(path: "None"))
        try "AABBCC\n".write(to: source, atomically: true, encoding: .utf8)
        #expect(throws: KeyDictionaryParseError.self) {
            try store.importUserDictionary(from: source, name: "Bad", family: .iclass)
        }
        try "AABBCCDDEEFF0011\n".write(to: source, atomically: true, encoding: .utf8)
        let item = try store.importUserDictionary(from: source, name: "Good", family: .iclass)
        try "0000000000000000\n".write(to: store.verifiedFileURL(for: item), atomically: true, encoding: .utf8)
        #expect(throws: KeyDictionaryStoreError.self) { try store.verifiedFileURL(for: item) }
        #expect(throws: KeyDictionaryStoreError.self) { try store.load() }
    }
}
