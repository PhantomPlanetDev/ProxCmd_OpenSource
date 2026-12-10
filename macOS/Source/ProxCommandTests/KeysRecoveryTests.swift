import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct KeysRecoveryTests {
    private func dictionary(_ family: KeyFamily, enabled: Bool = true) -> KeyDictionary {
        KeyDictionary(id: UUID(), name: "Keys", family: family, origin: .user,
                      version: nil, upstreamRevision: nil, sha256: String(repeating: "a", count: 64),
                      keyCount: 3, fileName: "keys.dic", cardID: nil, deviceIdentifier: nil,
                      createdAt: .now, enabled: enabled)
    }

    private func scan(_ technology: String, identifier: String = "70 CF 52 1A FE FF 12 E0") -> ScanResult {
        ScanResult(frequency: .hf, detection: .detected, technology: technology,
                   primaryIdentifier: identifier, identifierLabel: "CSN", rawOutput: "fixture",
                   command: .hfSearch)
    }

    private func command(_ method: RecoveryMethod, technology: String,
                         family: KeyFamily) throws -> RecoveryCommand {
        try RecoveryCommand(method: method, dictionary: dictionary(family),
                            fileURL: URL(fileURLWithPath: "/tmp/managed keys/keys.dic"),
                            scan: scan(technology))
    }

    @Test func terminalReadOnlyBlocksWritesScriptsAndUnknownWithFormattingVariants() throws {
        for text in ["lf t55xx write -b 1 -d 00000000 --verify",
                     "  LF  T55XX   WRITE  -b 1 -d 00000000 --verify  ",
                     "hf mf autopwn --1k", "hf mf fchk --emu", "hf iclass blacktears --blk 1",
                     "hf mfu setkey -k 0011", "hw bootloader", "lua myscript",
                     "script run example", "hf unapproved operation", "hf mf info; lf t55xx write"] {
            #expect(throws: TerminalCommandError.unsafe) {
                try TerminalCommandPolicy.validate(text, readOnly: true)
            }
        }
        #expect(TerminalCommandPolicy.classify(" LF T55XX WRITE -b 1 ") == .mutation)
        #expect(TerminalCommandPolicy.classify("hf mf info") == .readOnly)
        #expect(TerminalCommandPolicy.classify("hf mf fchk -f keys.dic") == .activeSecurity)
        #expect(try TerminalCommandPolicy.validate("  hf   mf   info  ") == "hf   mf   info")
        #expect(try TerminalCommandPolicy.validate("hf unapproved operation", readOnly: false) ==
                "hf unapproved operation")
        #expect(try TerminalCommandPolicy.validate("lf t55xx write -b 1 -d 00000000 --verify",
                                                   readOnly: false).hasPrefix("lf t55xx write"))
    }

    @Test func dictionaryValidationTracksInvalidDuplicatesAndKeyLengths() throws {
        let data = Data("AABBCCDDEEFF\naabbccddeeff\nBADKEY\n".utf8)
        let check = try KeyDictionaryParser.analyze(data, family: .mifareClassic)
        #expect(check.validKeyCount == 2)
        #expect(check.invalidLineCount == 1)
        #expect(check.duplicateKeyCount == 1)
        #expect(throws: KeyDictionaryParseError.invalidEntry) {
            try KeyDictionaryParser.countKeys(in: data, family: .mifareClassic)
        }
        #expect(try KeyDictionaryParser.countKeys(in: Data("0000000000000000\n".utf8), family: .desfire) == 1)
        #expect(try KeyDictionaryParser.countKeys(in: Data(String(repeating: "A", count: 48).utf8), family: .desfire) == 1)
        #expect(throws: KeyDictionaryParseError.invalidEntry) {
            try KeyDictionaryParser.countKeys(in: Data("AABBCCDD\n".utf8), family: .ultralightAES)
        }
    }

    @Test func recoveryCapabilityRequiresPositiveTechnologyAndEnabledDictionary() {
        let iclass = dictionary(.iclass)
        let available = RecoveryCapabilityRegistry.capabilities(scan: scan("iCLASS / PicoPass"),
            connected: true, dictionaries: [iclass])
        #expect(available.first(where: { $0.method == .iclassDictionary })?.available == true)
        #expect(available.first(where: { $0.method == .classicDictionary })?.available == false)
        let generic = RecoveryCapabilityRegistry.capabilities(scan: scan("ISO 14443-A"),
            connected: true, dictionaries: [iclass])
        #expect(generic.allSatisfy { !$0.available })
        let disabled = RecoveryCapabilityRegistry.capabilities(scan: scan("iCLASS / PicoPass"),
            connected: true, dictionaries: [dictionary(.iclass, enabled: false)])
        #expect(disabled.allSatisfy { !$0.available })
        #expect(RecoveryMethod.allCases.allSatisfy {
            $0.compatibleFamilies.contains($0.family)
        })
    }

    @Test func typedCommandsRejectCrossProtocolDictionaryAndUnsafePath() throws {
        let item = dictionary(.mifareClassic)
        #expect(throws: RecoveryCommandError.incompatibleDictionary) {
            try RecoveryCommand(method: .iclassDictionary, dictionary: item,
                fileURL: URL(fileURLWithPath: "/tmp/keys.dic"), scan: scan("iCLASS / PicoPass"))
        }
        #expect(throws: RecoveryCommandError.unsupportedCard) {
            try RecoveryCommand(method: .classicDictionary, dictionary: item,
                fileURL: URL(fileURLWithPath: "/tmp/keys.dic"), scan: scan("ISO 14443-A"))
        }
        let valid = try command(.classicDictionary, technology: "MIFARE Classic 1K",
                                family: .mifareClassic)
        #expect(valid.clientCommand == "hf mf fchk --1k -f \"/tmp/managed keys/keys.dic\"")
        #expect(valid.risk == .activeSecurity)
    }

    @Test func classicOutputParsesPartialMatrixAndNoKeyDistinctly() throws {
        let command = try command(.classicDictionary, technology: "MIFARE Classic 1K",
                                  family: .mifareClassic)
        let partial = """
        [=] Time in checkkeys (fast) 1.2s
        [+] Sec | Blk | key A        |res| key B        |res
        [+] 000 | 003 | A0A1A2A3A4A5 | 1 | ------------ | 0
        """
        let result = RecoveryOutputParser.parse(partial, command: command,
                                                expectedIdentifier: "01 02 03 04")
        #expect(result.outcome == .partial)
        #expect(result.keys == [RecoveredKey(hex: "A0A1A2A3A4A5", role: .keyA,
                                             sector: 0, application: nil, verified: true)])
        #expect(result.associatedPhysicalIdentifier == nil)
        #expect(result.rawOutput == partial)
        let none = RecoveryOutputParser.parse("[=] Time in checkkeys (fast) 1.2s\n[!] No keys found\n",
                                              command: command, expectedIdentifier: nil)
        #expect(none.outcome == .noKeyFound)
        #expect(none.keys.isEmpty)
        let error = RecoveryOutputParser.parse("[=] Time in checkkeys (fast) 1.2s\n[-] Tag lost\n[!] No keys found\n",
                                               command: command, expectedIdentifier: nil)
        #expect(error.outcome == .unparsed)
    }

    @Test func iclassResultAssociatesOnlyMatchingCSNAndPreservesUnknown() throws {
        let command = try command(.iclassDictionary, technology: "iCLASS / PicoPass", family: .iclass)
        let output = """
        [+] CSN: 70 CF 52 1A FE FF 12 E0
        [+] Searching for DEBIT key...
        [+] Found valid key FDCB5A52EA8F3090
        [+] time in iclass chk 1.0 seconds
        """
        let found = RecoveryOutputParser.parse(output, command: command,
            expectedIdentifier: "70 CF 52 1A FE FF 12 E0")
        #expect(found.outcome == .found)
        #expect(found.associatedPhysicalIdentifier == "70 CF 52 1A FE FF 12 E0")
        #expect(found.keys.first?.hex == "FDCB5A52EA8F3090")
        let changed = RecoveryOutputParser.parse(output, command: command,
            expectedIdentifier: "00 00 00 00 00 00 00 01")
        #expect(changed.outcome == .cardChanged)
        #expect(changed.keys.isEmpty)
        let malformed = RecoveryOutputParser.parse("[+] Found valid key FDCB5A52EA8F3090",
            command: command, expectedIdentifier: nil)
        #expect(malformed.outcome == .unparsed)
        #expect(malformed.keys.isEmpty)
        let cancelled = RecoveryOutputParser.parse(output, command: command,
            expectedIdentifier: "70 CF 52 1A FE FF 12 E0", cancelled: true)
        #expect(cancelled.outcome == .cancelled)
        #expect(cancelled.keys.isEmpty)
    }

    @Test func plusUltralightAndDesfireUseSourceSpecificSuccessShapes() throws {
        let plus = try command(.plusDictionary, technology: "MIFARE Plus", family: .mifarePlus)
        let plusOutput = """
        [=] time in checkkeys 2 seconds
        [=] Sec | key A                            | key B
        [=] 000 | 000102030405060708090A0B0C0D0E0F | --------------------------------
        """
        #expect(RecoveryOutputParser.parse(plusOutput, command: plus,
            expectedIdentifier: nil).outcome == .partial)
        let ultralight = try command(.ultralightDictionary, technology: "MIFARE Ultralight AES",
                                     family: .ultralightAES)
        let ulOutput = "[+] Target key 0 -- found valid key [ 000102030405060708090A0B0C0D0E0F ]"
        #expect(RecoveryOutputParser.parse(ulOutput, command: ultralight,
            expectedIdentifier: nil).keys.count == 1)
        let desfire = try command(.desfireDictionary, technology: "MIFARE DESFire", family: .desfire)
        let desOutput = "[=] Checking aid 000000\n[+] Found AES Key 00... 000102030405060708090A0B0C0D0E0F"
        #expect(RecoveryOutputParser.parse(desOutput, command: desfire,
            expectedIdentifier: nil).outcome == .found)
    }

    @Test func vaultStoresSecretsOutsideMetadataAndDoesNotCrossAssociate() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "Vault-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let secrets = MemorySecretStore()
        let vault = KeyVault(store: KeyVaultStore(fileURL: root.appending(path: "keys.json"),
                                                  secrets: secrets))
        let entry = try vault.add(name: "Sector 0 A", hex: "A0A1A2A3A4A5", technology: .mifareClassic,
                                  role: .keyA, physicalIdentifier: "01 02 03 04", sector: 0,
                                  origin: .recovered, method: "Dictionary", verified: true)
        #expect(entry.physicalIdentifier == "01 02 03 04")
        #expect(entry.origin == .recovered)
        #expect(entry.verified)
        #expect(entry.recoveredAt != nil)
        let metadata = try String(contentsOf: root.appending(path: "keys.json"), encoding: .utf8)
        #expect(!metadata.contains("A0A1A2A3A4A5"))
        #expect(try vault.reveal(entry) == "A0A1A2A3A4A5")
        let reopened = KeyVault(store: KeyVaultStore(fileURL: root.appending(path: "keys.json"),
                                                     secrets: secrets))
        #expect(reopened.entries.map(\.id) == [entry.id])
        #expect(reopened.entries.first?.physicalIdentifier == "01 02 03 04")
        #expect(try reopened.reveal(entry) == "A0A1A2A3A4A5")
        try reopened.delete(entry)
        #expect(reopened.entries.isEmpty)
        #expect(secrets.values.isEmpty)
    }

    @Test func dictionaryEnableStatePersistsWithoutChangingManagedFile() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "Dictionaries-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appending(path: "input.dic")
        try "AABBCCDDEEFF0011\n".write(to: source, atomically: true, encoding: .utf8)
        let store = KeyDictionaryStore(rootURL: root.appending(path: "Keys"),
                                       baselineURL: root.appending(path: "None"))
        let item = try store.importUserDictionary(from: source, name: "Test", family: .iclass)
        let original = try Data(contentsOf: store.verifiedFileURL(for: item))
        try store.setEnabled(false, for: item.id)
        #expect(try store.load().first?.isEnabled == false)
        #expect(try Data(contentsOf: store.verifiedFileURL(for: item)) == original)
        try store.setEnabled(true, for: item.id)
        #expect(try store.load().first?.isEnabled == true)
    }

    @Test func recoveryDisconnectFailsPendingSessionWithoutCreatingResult() async throws {
        let transport = RecoveryFixtureTransport()
        let connection = ConnectionModel(transport: transport,
            clientURL: URL(fileURLWithPath: "/usr/bin/true"), automaticallyConnect: false)
        connection.connect()
        let bundle = Bundle(for: KeysRecoveryFixtureBundle.self)
        let versionURL = try #require(bundle.url(forResource: "pm5-hw-version-live", withExtension: "txt"))
        transport.onOutput?(try Data(contentsOf: versionURL))
        transport.onCommandCompleted?()
        connection.execute(.hfSearch)
        let scanURL = try #require(bundle.url(forResource: "iclass-hf-search-live", withExtension: "txt"))
        transport.onOutput?(try Data(contentsOf: scanURL))
        transport.onCommandCompleted?()
        let scan = try #require(connection.scanResult)
        let command = try RecoveryCommand(method: .iclassDictionary,
            dictionary: dictionary(.iclass), fileURL: URL(fileURLWithPath: "/tmp/keys.dic"),
            scan: scan)
        connection.readOnlyMode = false
        let task = Task { try await connection.executeRecovery(command) }
        for _ in 0..<10 where !connection.recoveryActive { await Task.yield() }
        #expect(connection.recoveryActive)
        #expect(transport.recoveryCommands == [command.clientCommand])
        connection.disconnect()
        await #expect(throws: Error.self) { try await task.value }
        #expect(!connection.recoveryActive)
    }
}

private final class KeysRecoveryFixtureBundle {}

private final class MemorySecretStore: KeySecretStore {
    var values: [UUID: Data] = [:]
    func save(_ data: Data, for id: UUID) throws { values[id] = data }
    func load(for id: UUID) throws -> Data {
        guard let data = values[id] else { throw KeySecretStoreError.missing }
        return data
    }
    func delete(for id: UUID) throws { values.removeValue(forKey: id) }
}

@MainActor
private final class RecoveryFixtureTransport: DeviceTransport {
    var onOutput: ((Data) -> Void)?
    var onExit: ((Int32) -> Void)?
    var onCommandCompleted: (() -> Void)?
    var onFailure: ((String) -> Void)?
    var recoveryCommands: [String] = []

    func availableEndpoints() -> [ConnectionEndpoint] {
        [ConnectionEndpoint(transport: .usb, address: "/dev/cu.test")]
    }
    func connect(executable: URL, endpoint: ConnectionEndpoint) throws { }
    func send(_ command: DeviceCommand) throws { }
    func sendRecovery(_ command: RecoveryCommand) throws {
        recoveryCommands.append(command.clientCommand)
    }
    func disconnect() { }
}
