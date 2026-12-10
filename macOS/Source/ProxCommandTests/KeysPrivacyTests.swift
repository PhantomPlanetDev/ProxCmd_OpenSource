import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct KeysPrivacyTests {
    private let secret = "A0A1A2A3A4A5A6A7"
    private let csn = "70 CF 52 1A FE FF 12 E0"

    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: #require(Bundle(for: PrivacyFixtures.self).url(forResource: name, withExtension: "txt")))
    }

    private func prepared() throws -> (ConnectionModel, PrivacyTransport) {
        let transport = PrivacyTransport()
        let connection = ConnectionModel(transport: transport, clientURL: URL(fileURLWithPath: "/usr/bin/false"),
            automaticallyConnect: false, automaticallyDiscover: false)
        connection.refreshEndpoints()
        connection.connect()
        transport.complete(try fixture("pm5-hw-version-live"))
        connection.execute(.hfSearch)
        transport.complete(try fixture("iclass-hf-search-live"))
        connection.readCard()
        transport.complete(try fixture("iclass-info-live"))
        connection.readOnlyMode = false
        try #require(connection.canUseKeys)
        connection.clearOutput()
        return (connection, transport)
    }

    @Test func securityLockFollowsReadOnlyWithoutTouchingSecrets() throws {
        let (connection, transport) = try prepared()
        defer { connection.disconnect() }
        let command = try SecurityCommand(dictionary: dictionary(), fileURL: URL(fileURLWithPath: "/tmp/fixture.dic"))
        connection.readOnlyMode = true
        #expect(!connection.canUseKeys)
        #expect(throws: (any Error).self) { try connection.runSecurityCheck(command, expectedCSN: csn) }
        #expect(!connection.securityActive)
        connection.readOnlyMode = false
        #expect(connection.canUseKeys)
        try connection.runSecurityCheck(command, expectedCSN: csn)
        transport.onCommandCompleted?()
        connection.readOnlyMode = true
        #expect(!connection.canUseKeys)
        #expect(throws: (any Error).self) { try connection.runSecurityCheck(command, expectedCSN: csn) }
    }

    private func dictionary(mode: IClassKeyCheckMode = .standard) -> KeyDictionary {
        KeyDictionary(id: UUID(), name: "Synthetic", family: .iclass, origin: .user, version: nil,
            upstreamRevision: nil, sha256: "fixture", keyCount: 1, fileName: "elite.dic", cardID: nil,
            deviceIdentifier: nil, createdAt: .now, iclassMode: mode)
    }

    @Test func scanCheckOutputAndLateTailsNeverReachTerminalOrLogs() throws {
        let (connection, transport) = try prepared()
        defer { connection.disconnect() }
        let command = try SecurityCommand(dictionary: dictionary(), fileURL: URL(fileURLWithPath: "/tmp/fixture.dic"))
        try connection.runSecurityCheck(command, expectedCSN: csn)
        transport.onOutput?(Data("[+] CSN: \(csn)\n[+] Searching for DEBIT key...\n[+] Found valid key \(secret)\n[+] time in iclass chk 1.0 seconds".utf8))
        transport.onCommandCompleted?()
        #expect(connection.securityResult?.outcome == .matched(secret))
        transport.onOutput?(Data("late secret \(secret)\nfragment \(secret)".utf8))
        #expect(connection.output.isEmpty)
        #expect(connection.outputEvents.isEmpty)
        #expect(connection.displayedTerminalOutput(showTimestamps: true).isEmpty)
        let log = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".txt")
        defer { try? FileManager.default.removeItem(at: log) }
        try connection.displayedTerminalOutput(showTimestamps: false).write(to: log, atomically: true, encoding: .utf8)
        #expect(try String(contentsOf: log, encoding: .utf8).isEmpty)
        var history: [(String, String)] = []
        connection.onTerminalCommandCompleted = { history.append(($0, $1)) }
        try connection.executeTerminal("hw version")
        transport.complete(Data("normal terminal output\n".utf8))
        #expect(connection.output == "normal terminal output\n")
        #expect(history.count == 1 && history.first?.0 == "hw version")
        #expect(history.first?.1 == "normal terminal output\n")
    }

    @Test func genericCheckAndFailureOutputRemainPrivate() async throws {
        let (connection, transport) = try prepared()
        let scan = try #require(connection.scanResult)
        let command = try RecoveryCommand(method: .iclassDictionary, dictionary: dictionary(mode: .elite),
            fileURL: URL(fileURLWithPath: "/tmp/fixture.dic"), scan: scan)
        let task = Task { try await connection.executeRecovery(command) }
        for _ in 0..<50 where !connection.recoveryActive { await Task.yield() }
        try #require(connection.recoveryActive)
        transport.onOutput?(Data("Found \(secret)\nunterminated \(secret)".utf8))
        transport.onFailure?("failure with \(secret)")
        _ = try? await task.value
        #expect(connection.output.isEmpty)
        #expect(connection.outputEvents.isEmpty)
        #expect(connection.errorMessage?.contains(secret) == false)
        #expect(connection.errorMessage?.contains("key operation stopped") == true)
    }

    @Test func protectedReadRepresentationsStayRedactedAndIsolated() async throws {
        let (connection, transport) = try prepared()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { connection.disconnect(); try? FileManager.default.removeItem(at: root) }
        let vault = KeyVault(store: KeyVaultStore(fileURL: root.appending(path: "keys.json"), secrets: PrivacySecrets()))
        let entry = try vault.add(name: "Test", hex: secret, technology: .iclass, role: .other)
        let command = try ProtectedReadCommand(scan: #require(connection.scanResult),
            information: #require(connection.cardRead.result), entry: entry, keyHex: secret)
        let task = Task { try await connection.executeProtectedRead(command) }
        for _ in 0..<50 where !connection.protectedReadActive { await Task.yield() }
        transport.complete(Data((command.displayedKeyVariants.map { "key " + $0.lowercased() }.joined(separator: "\n") + "\n").utf8))
        let result = try await task.value
        for variant in command.displayedKeyVariants {
            #expect(!result.rawOutput.localizedCaseInsensitiveContains(variant))
        }
        #expect(result.rawOutput.contains("[hidden key]"))
        #expect(connection.output.isEmpty)
    }

    @Test func revealAndCopyAreExplicitAndVaultBacked() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let secrets = PrivacySecrets()
        let vault = KeyVault(store: KeyVaultStore(fileURL: root.appending(path: "keys.json"), secrets: secrets))
        let entry = try vault.add(name: "Test", hex: secret, technology: .iclass, role: .other)
        let presentation = KeySecretPresentation()
        #expect(presentation.value == nil && presentation.accessibilityState == "Key hidden")
        #expect(secrets.reads == 0)
        presentation.reveal(entry, in: vault)
        #expect(presentation.value == secret && secrets.reads == 1)
        presentation.hide()
        #expect(presentation.value == nil)
        var clipboard: String?
        presentation.copy(entry, in: vault) { clipboard = $0 }
        #expect(clipboard == secret && secrets.reads == 2 && presentation.value == nil)
        #expect(try String(contentsOf: root.appending(path: "keys.json"), encoding: .utf8).contains(secret) == false)
    }

    @Test func explicitEliteModeSurvivesPersistenceAndBlocksOrdinaryRead() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appending(path: "elite.dic")
        try Data((secret + "\n").utf8).write(to: source)
        let store = KeyDictionaryStore(rootURL: root.appending(path: "dicts"), baselineURL: root.appending(path: "absent"))
        let ordinary = try store.importUserDictionary(from: source, name: "elite", family: .iclass)
        #expect(ordinary.checkMode == .standard)
        let elite = try store.importUserDictionary(from: source, name: "chosen", family: .iclass, iclassMode: .elite)
        #expect(try store.load().first(where: { $0.id == elite.id })?.checkMode == .elite)
        let ordinaryCommand = try SecurityCommand(dictionary: ordinary, fileURL: store.verifiedFileURL(for: ordinary))
        let eliteCommand = try SecurityCommand(dictionary: elite, fileURL: store.verifiedFileURL(for: elite))
        #expect(!ordinaryCommand.clientCommand.contains("--elite"))
        #expect(eliteCommand.clientCommand == "hf iclass chk -f \"" + (try store.verifiedFileURL(for: elite)).path + "\" --elite")
        #expect(eliteCommand.risk == .activeSecurity)
        #expect(throws: (any Error).self) { try store.importUserDictionary(from: source, name: "wrong", family: .desfire, iclassMode: .elite) }
        try Data("00000000\n".utf8).write(to: source)
        #expect(throws: (any Error).self) { try store.importUserDictionary(from: source, name: "short", family: .iclass, iclassMode: .elite) }
        let (connection, _) = try prepared()
        defer { connection.disconnect() }
        let vault = KeyVault(store: KeyVaultStore(fileURL: root.appending(path: "keys.json"), secrets: PrivacySecrets()))
        let entry = try vault.add(name: "Elite", hex: secret, technology: .iclass, role: .other, iclassMode: .elite)
        #expect(!entry.permitsStandardIClassRead)
        #expect(throws: ProtectedReadError.incompatibleKey) {
            try ProtectedReadCommand(scan: #require(connection.scanResult), information: #require(connection.cardRead.result), entry: entry, keyHex: secret)
        }
    }

    @Test func curatedProvenanceEstablishesEliteWithoutFilenameGuessing() throws {
        let source = try #require(CuratedDictionaryCatalog.sources.first(where: { $0.iclassMode == .elite }))
        let dictionary = KeyDictionary(id: UUID(), name: "Renamed", family: .iclass, origin: .trustedDownload,
            version: "v4.23346", upstreamRevision: "dc0110c29d320e04b37ea436ee2924901407ae72",
            sha256: source.sha256, keyCount: 729, fileName: "keys.dic", cardID: nil, deviceIdentifier: nil,
            createdAt: .now, sourceURL: source.sourceURL.absoluteString)
        let command = try SecurityCommand(dictionary: dictionary, fileURL: URL(fileURLWithPath: "/tmp/keys.dic"))
        #expect(command.iclassMode == .elite && command.clientCommand.hasSuffix(" --elite"))
        let output = "[+]     CSN: \(csn)\n[+] Searching for DEBIT key...\n[+] Found valid key \(secret)\n[+] time in iclass chk 1.0 seconds\n"
        #expect(IClassKeyCheckParser.parse(output, expectedCSN: csn, command: command).iclassMode == .elite)
        #expect(IClassKeyCheckParser.parse(output, expectedCSN: csn, command: command).outcome == .matched(secret))
        #expect(IClassKeyCheckParser.parse(output, expectedCSN: "00 00 00 00 00 00 00 00", command: command).outcome == .cardChanged)
        #expect(IClassKeyCheckParser.parse("unknown", expectedCSN: csn, command: command).outcome == .unknown)
    }
}

private final class PrivacyFixtures: NSObject {}
private final class PrivacySecrets: KeySecretStore {
    var values: [UUID: Data] = [:]
    var reads = 0
    func save(_ data: Data, for id: UUID) throws { values[id] = data }
    func load(for id: UUID) throws -> Data { reads += 1; return try #require(values[id]) }
    func delete(for id: UUID) throws { values.removeValue(forKey: id) }
}
@MainActor
private final class PrivacyTransport: DeviceTransport {
    var onOutput: ((Data) -> Void)?
    var onExit: ((Int32) -> Void)?
    var onCommandCompleted: (() -> Void)?
    var onFailure: ((String) -> Void)?
    func availableEndpoints() -> [ConnectionEndpoint] { [.init(transport: .usb, address: "/dev/cu.fixture")] }
    func connect(executable: URL, endpoint: ConnectionEndpoint) throws {}
    func send(_ command: DeviceCommand) throws {}
    func sendSecurity(_ command: SecurityCommand) throws {}
    func sendRecovery(_ command: RecoveryCommand) throws {}
    func sendProtectedRead(_ command: ProtectedReadCommand) throws {}
    func sendTerminal(_ command: String) throws {}
    func disconnect() {}
    func complete(_ data: Data) { onOutput?(data); onCommandCompleted?() }
}
