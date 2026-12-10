import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct SecurityWorkflowTests {
    @Test func legacyRawHistoryRemainsReadableWithoutNewPlaintextCopies() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "LegacyChecks-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let secrets = SecurityMemorySecrets()
        let store = SecurityCheckHistoryStore(rootURL: root, secrets: secrets)
        let id = UUID()
        let result = SecurityCheckResult(outcome: .noMatch, csn: nil,
                                         dictionaryID: id, dictionaryHash: "hash", rawOutput: "raw secret")
        let record = try store.save(result, cardID: nil, matchedKeyDictionaryID: nil)
        let rawFile = root.appending(path: record.id.uuidString + "/raw-output.txt")
        #expect(!FileManager.default.fileExists(atPath: rawFile.path))
        try secrets.delete(for: record.id)
        try "legacy output".write(to: rawFile, atomically: true, encoding: .utf8)
        #expect(try store.rawOutput(for: record) == "legacy output")
    }

    @Test func matchedKeyPersistsWithProvenanceAndMismatchInvalidatesScan() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "Security-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let library = CardLibrary(store: CardLibraryStore(rootURL: root.appending(path: "Library")))
        let keys = KeysLibrary(store: KeyDictionaryStore(rootURL: root.appending(path: "Keys"),
                                                          baselineURL: root.appending(path: "NoBaseline")))
        let historyRoot = root.appending(path: "History")
        let vault = KeyVault(store: KeyVaultStore(fileURL: root.appending(path: "Vault/keys.json"),
                                                  secrets: SecurityMemorySecrets()))
        let historyStore = SecurityCheckHistoryStore(rootURL: historyRoot, secrets: SecurityMemorySecrets())
        let security = SecurityService(historyStore: historyStore, vault: vault)
        let dictionarySource = root.appending(path: "known.dic")
        try "FDCB5A52EA8F3090\n".write(to: dictionarySource, atomically: true, encoding: .utf8)
        try keys.importUserDictionary(from: dictionarySource, name: "Known", family: .iclass, cardID: nil)
        let dictionary = try #require(keys.dictionaries.first)
        let transport = SecurityTransport()
        let connection = ConnectionModel(transport: transport, clientURL: URL(fileURLWithPath: "/usr/bin/false"),
                                         automaticallyConnect: false)
        connection.connect()
        let fixture = try #require(Bundle(for: SecurityFixtureBundle.self)
            .url(forResource: "pm5-hw-version-live", withExtension: "txt"))
        transport.onOutput?(try Data(contentsOf: fixture))
        transport.onCommandCompleted?()
        #expect(connection.status == .connected)
        connection.execute(.hfSearch)
        transport.onOutput?(Data("[+] iCLASS / Picopass CSN: 70 CF 52 1A FE FF 12 E0\n[+] Valid iCLASS tag / PicoPass tag found\n".utf8))
        transport.onCommandCompleted?()
        connection.readCard()
        transport.onOutput?(Data("[=] --- Tag Information -------------------------------------\n[+] CSN: 70 CF 52 1A FE FF 12 E0 uid\n".utf8))
        transport.onCommandCompleted?()
        let scan = try #require(connection.scanResult)
        let info = try #require(connection.cardRead.result)
        let saved = try library.save(name: "Test", formFactor: "Card", scan: scan, information: info)
        connection.readOnlyMode = false
        security.checkKeys(using: dictionary, connection: connection, keys: keys, library: library)
        #expect(connection.securityActive)
        #expect(!connection.canExecute)
        #expect(transport.securityCommands.count == 1)
        let output = checkOutput(csn: "70 CF 52 1A FE FF 12 E0")
        transport.onOutput?(Data(output.utf8))
        transport.onCommandCompleted?()
        #expect(security.lastResult?.outcome == .matched("FDCB5A52EA8F3090"))
        let recovered = try #require(vault.entries.first)
        #expect(recovered.cardID == saved.id)
        #expect(recovered.physicalIdentifier == "70 CF 52 1A FE FF 12 E0")
        #expect(try vault.reveal(recovered) == "FDCB5A52EA8F3090")
        #expect(security.history.first?.matchedKeyDictionaryID == nil)
        let firstHistory = try #require(security.history.first)
        #expect(try historyStore.rawOutput(for: firstHistory) == output)
        #expect(!FileManager.default.fileExists(atPath:
            historyRoot.appending(path: firstHistory.id.uuidString + "/raw-output.txt").path))
        connection.readOnlyMode = false
        security.checkKeys(using: dictionary, connection: connection, keys: keys, library: library)
        transport.onOutput?(Data(checkOutput(csn: "00 00 00 00 00 00 00 01").utf8))
        transport.onCommandCompleted?()
        #expect(security.lastResult?.outcome == .cardChanged)
        #expect(connection.scanResult == nil)
        #expect(security.history.first(where: { $0.outcome == "Card changed" })?.cardID == nil)
        #expect(vault.entries.count == 1)
        #expect(transport.securityCommands.count == 2)
    }

    private func checkOutput(csn: String) -> String {
        """
        [+] Reading tag CSN / CCNR...
        [+] CSN: \(csn)
        [+] CCNR: FF FF FF FF 00 00 00 00 00 00 00 00
        [+] Searching for DEBIT key...
        [+] Found valid key FDCB5A52EA8F3090
        [+] time in iclass chk 1.0 seconds

        """
    }
}

private final class SecurityFixtureBundle: NSObject {}

private final class SecurityMemorySecrets: KeySecretStore {
    var values: [UUID: Data] = [:]
    func save(_ data: Data, for id: UUID) throws { values[id] = data }
    func load(for id: UUID) throws -> Data {
        guard let data = values[id] else { throw KeySecretStoreError.missing }
        return data
    }
    func delete(for id: UUID) throws { values.removeValue(forKey: id) }
}

@MainActor
private final class SecurityTransport: DeviceTransport {
    var onOutput: ((Data) -> Void)?
    var onExit: ((Int32) -> Void)?
    var onCommandCompleted: (() -> Void)?
    var onFailure: ((String) -> Void)?
    var securityCommands: [SecurityCommand] = []

    func availableEndpoints() -> [ConnectionEndpoint] {
        [ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem-test")]
    }
    func connect(executable: URL, endpoint: ConnectionEndpoint) throws { }
    func send(_ command: DeviceCommand) throws { }
    func sendSecurity(_ command: SecurityCommand) throws { securityCommands.append(command) }
    func disconnect() { }
}
