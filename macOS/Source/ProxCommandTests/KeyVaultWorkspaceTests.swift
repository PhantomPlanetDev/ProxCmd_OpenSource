import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct KeyVaultWorkspaceTests {
    @Test func navigationRetainsLegacyPreferencesAndAddsSecurityTools() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let data = Data(#"{"order":["home","keys","terminal"],"hidden":["keys"]}"#.utf8)
        defaults.set(data, forKey: "sidebarPreferences")
        let preferences = AppPreferences(defaults: defaults)
        #expect(AppSection.keys.rawValue == "keys")
        #expect(AppSection.keys.title == "Key Vault")
        #expect(AppSection.securityTools.title == "Security Tools")
        #expect(preferences.sidebarOrder.prefix(4) == [.home, .keys, .securityTools, .terminal])
        #expect(preferences.hiddenSections.contains(.keys))
        #expect(preferences.visibleSections.contains(.securityTools))
        #expect(defaults.data(forKey: "sidebarPreferences") == data)
    }

    @Test func vaultViewsHaveManagementOnlyDependenciesAndExplicitSecretControls() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let names = ["KeysView", "DictionaryPanel", "DictionaryDetailsView", "DictionaryImportView",
                     "DictionaryDownloadsView", "KeyVaultPanel", "SavedKeyDetailsView", "AddSavedKeyView"]
        for name in names {
            let text = try String(contentsOf: root.appending(path: "ProxCommand/UI/\(name).swift"), encoding: .utf8)
            #expect(!text.contains("ConnectionModel"))
            #expect(!text.contains("SecurityService"))
            #expect(!text.contains("RecoveryService"))
            #expect(!text.contains("Button(\"Check Keys\""))
            #expect(!text.contains("Button(\"Read with Key\""))
        }
        let details = try String(contentsOf: root.appending(path: "ProxCommand/UI/SavedKeyDetailsView.swift"), encoding: .utf8)
        #expect(details.contains("KeySecretControls"))
        #expect(details.contains(".confirmationDialog"))
        #expect(details.contains("Button(\"Cancel\", role: .cancel) {}"))
        let dictionaries = try String(contentsOf: root.appending(path: "ProxCommand/UI/DictionaryDetailsView.swift"), encoding: .utf8)
        #expect(dictionaries.contains("dictionary.canRemoveLocalCopy"))
        #expect(dictionaries.contains(".confirmationDialog"))
        #expect(dictionaries.contains("Button(\"Cancel\", role: .cancel) {}"))
    }

    @Test func userDeletionPreservesOriginalOtherDictionariesAndRejectsBundlesAndSymlinks() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appending(path: "source.dic")
        try Data("A0A1A2A3A4A5A6A7\n".utf8).write(to: source)
        let store = KeyDictionaryStore(rootURL: root.appending(path: "Keys"))
        let first = try store.importUserDictionary(from: source, name: "First", family: .iclass)
        let second = try store.importUserDictionary(from: source, name: "Second", family: .iclass)
        let saved = try Data(contentsOf: store.verifiedFileURL(for: second))
        try store.delete(first)
        #expect(try !store.load().contains { $0.id == first.id })
        #expect(try Data(contentsOf: store.verifiedFileURL(for: second)) == saved)
        #expect(try Data(contentsOf: source) == saved)
        let bundled = try #require(store.load().first { $0.origin == .bundledDefault })
        #expect(throws: KeyDictionaryStoreError.notRemovable) { try store.delete(bundled) }
        _ = try store.verifiedFileURL(for: bundled)
        let itemFolder = try store.verifiedFileURL(for: second).deletingLastPathComponent()
        let outside = root.appending(path: "Outside")
        try FileManager.default.moveItem(at: itemFolder, to: outside)
        try FileManager.default.createSymbolicLink(at: itemFolder, withDestinationURL: outside)
        #expect(throws: KeyDictionaryStoreError.corrupted) { try store.delete(second) }
        #expect(FileManager.default.fileExists(atPath: outside.appending(path: "keys.dic").path))
    }

    @Test func curatedDownloadVerifiesPinnedBytesAndLocalDeletionAllowsDownloadAgain() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let keys = KeysLibrary(store: KeyDictionaryStore(rootURL: root))
        let source = try #require(CuratedDictionaryCatalog.sources.first)
        let client = try #require(ClientLocation.bundledURL)
        let data = try Data(contentsOf: client.deletingLastPathComponent().appending(path: "dictionaries/" + source.fileName))
        let response = try #require(HTTPURLResponse(url: source.sourceURL, statusCode: 200, httpVersion: nil, headerFields: nil))
        await keys.download(source) { url in
            #expect(url == source.sourceURL)
            return (data, response)
        }
        #expect(keys.errorMessage == nil)
        #expect(keys.isDownloaded(source))
        #expect(keys.downloadingIDs.isEmpty)
        await keys.download(source) { _ in Issue.record("A verified local copy should be reused"); return (data, response) }
        let item = try #require(keys.dictionaries.first { $0.origin == .trustedDownload })
        #expect(item.checkMode == .elite)
        try keys.delete(item)
        #expect(!keys.isDownloaded(source))
        #expect(CuratedDictionaryCatalog.sources.contains(source))
        await keys.download(source) { _ in (Data("A0A1A2A3A4A5A6A7\n".utf8), response) }
        #expect(!keys.isDownloaded(source))
        #expect(keys.errorMessage != nil)
    }

    @Test func bundledAdditionalListsDoNotBecomeProtocolDictionaries() throws {
        let store = KeyDictionaryStore(rootURL: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let modeled = try store.load()
        let additional = try store.additionalCandidateLists()
        #expect(modeled.count == 7)
        #expect(additional.count == 37)
        #expect(Set(additional).isDisjoint(with: modeled.map(\.fileName)))
        #expect(modeled.allSatisfy { DictionaryGroup.protocolLists.contains($0) })
    }

    @Test func savedKeyManagementFiltersMetadataAndPreservesKeychainBoundary() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let secrets = WorkspaceSecrets()
        let vault = KeyVault(store: KeyVaultStore(fileURL: root.appending(path: "keys.json"), secrets: secrets))
        let first = try vault.add(name: "Zulu", hex: "A0A1A2A3A4A5A6A7", technology: .iclass, role: .other,
                                  date: Date(timeIntervalSince1970: 10))
        let second = try vault.add(name: "Alpha", hex: "AABBCCDDEEFF", technology: .mifareClassic, role: .keyA,
                                  sector: 4, date: Date(timeIntervalSince1970: 20))
        #expect(KeyResourcePresentation.savedKeys(vault.entries, query: "A0A1", family: nil, sort: .name).isEmpty)
        #expect(KeyResourcePresentation.savedKeys(vault.entries, query: "Key A", family: nil, sort: .name) == [second])
        #expect(KeyResourcePresentation.savedKeys(vault.entries, query: "", family: .iclass, sort: .name) == [first])
        #expect(KeyResourcePresentation.savedKeys(vault.entries, query: "", family: nil, sort: .newest).first == second)
        #expect(secrets.reads == 0)
        let presentation = KeySecretPresentation()
        #expect(presentation.value == nil)
        var clipboard: String?
        presentation.copy(first, in: vault) { clipboard = $0 }
        #expect(clipboard == "A0A1A2A3A4A5A6A7" && presentation.value == nil)
        presentation.reveal(first, in: vault)
        #expect(presentation.value == clipboard)
        presentation.hide()
        #expect(presentation.value == nil)
        #expect(throws: KeyVaultStoreError.invalidKey) {
            try vault.add(name: "Wrong", hex: "AABB", technology: .iclass, role: .other)
        }
        try vault.delete(first)
        #expect(vault.entries == [second])
        #expect(secrets.values[first.id] == nil)
        #expect(try String(contentsOf: root.appending(path: "keys.json"), encoding: .utf8).contains("AABBCCDDEEFF") == false)
        #expect(KeyResourcePresentation.roles(for: .iclass).contains(.keyA) == false)
        #expect(KeyResourcePresentation.roles(for: .mifareClassic).contains(.keyA))
    }
}

private final class WorkspaceSecrets: KeySecretStore {
    var values: [UUID: Data] = [:]
    var reads = 0
    func save(_ data: Data, for id: UUID) throws { values[id] = data }
    func load(for id: UUID) throws -> Data { reads += 1; return try #require(values[id]) }
    func delete(for id: UUID) throws { values.removeValue(forKey: id) }
}
