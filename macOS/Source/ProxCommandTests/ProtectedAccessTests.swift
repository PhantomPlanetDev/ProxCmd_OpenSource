import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct ProtectedAccessTests {
    private let endpoint = ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem-fixture")
    private let csn = "70 CF 52 1A FE FF 12 E0"

    private func fixture(_ name: String) throws -> String {
        let url = try #require(Bundle(for: ProtectedAccessFixtureBundle.self)
            .url(forResource: name, withExtension: "txt"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func prepared(_ route: ConnectionClientRoute, version: String) throws ->
        (ConnectionModel, ProtectedAccessTransport) {
        let transport = ProtectedAccessTransport(endpoint: endpoint)
        let connection = ConnectionModel(transport: transport,
            clientURL: URL(fileURLWithPath: "/usr/bin/true"),
            initialRoute: route, automaticallyConnect: false)
        connection.connect()
        transport.complete(version)
        try #require(connection.status == .connected,
                     "\(route.rawValue): \(connection.errorMessage ?? "no error")")
        connection.execute(.hfSearch)
        transport.complete(try fixture("iclass-hf-search-live"))
        connection.readCard()
        transport.complete(try fixture("iclass-info-live"))
        #expect(connection.cardRead.result?.csn == csn)
        connection.readOnlyMode = false
        return (connection, transport)
    }

    private func vault() throws -> (KeyVault, KeyVaultEntry, URL) {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let vault = KeyVault(store: KeyVaultStore(fileURL: root.appending(path: "keys.json"),
            secrets: ProtectedAccessMemorySecrets()))
        let entry = try vault.add(name: "Test iCLASS key", hex: "A0A1A2A3A4A5A6A7",
                                  technology: .iclass, role: .keyA, physicalIdentifier: csn)
        return (vault, entry, root)
    }

    @Test func keyVaultReadRoutesThroughEachMatchingClientAndHidesKey() async throws {
        let cases: [(ConnectionClientRoute, String)] = [
            (.proxmark5, "pm5-hw-version-live"),
            (.proxmark3, "pm3-512-v4.23346-source-derived"),
            (.iCopyXFlash, "icopy-x-flash-hw-version-live")
        ]
        for (route, fixtureName) in cases {
            let (connection, transport) = try prepared(route, version: fixture(fixtureName))
            let (vault, entry, root) = try vault()
            defer { try? FileManager.default.removeItem(at: root) }
            let access = ProtectedAccessService()
            let task = Task { await access.read(entry: entry, vault: vault, connection: connection) }
            for _ in 0..<20 where transport.protectedCommands.isEmpty { await Task.yield() }
            #expect(transport.protectedCommands.count == 1)
            #expect(transport.protectedCommands.first?.clientCommand ==
                    "hf iclass dump --ns -k A0A1A2A3A4A5A6A7")
            transport.complete("[usb] hf iclass dump --ns -k A0A1A2A3A4A5A6A7\n[=] AA1 A0 A1 A2 A3 A4 A5 A6 A7\n[+]     CSN: \(csn)  uid\n[=] Called with no save option\n")
            await task.value
            #expect(access.errorMessage == nil)
            #expect(access.result?.outcome == .complete)
            #expect(access.result?.associatedCSN == csn)
            #expect(access.result?.rawOutput.contains("[hidden key]") == true)
            #expect(connection.output.contains("A0A1A2A3A4A5A6A7") == false)
            #expect(access.result?.rawOutput.contains("A0A1A2A3A4A5A6A7") == false)
            #expect(access.result?.rawOutput.contains("A0 A1 A2 A3 A4 A5 A6 A7") == false)
            connection.disconnect()
        }
    }

    @Test func changedCardCSNRejectsProtectedResult() async throws {
        let (connection, transport) = try prepared(.proxmark5, version: fixture("pm5-hw-version-live"))
        let (vault, entry, root) = try vault()
        defer { try? FileManager.default.removeItem(at: root) }
        let access = ProtectedAccessService()
        let task = Task { await access.read(entry: entry, vault: vault, connection: connection) }
        for _ in 0..<20 where transport.protectedCommands.isEmpty { await Task.yield() }
        transport.complete("[+]     CSN: 01 02 03 04 05 06 07 08  uid\n")
        await task.value
        #expect(access.result?.outcome == .cardChanged)
        #expect(access.result?.associatedCSN == nil)
    }

    @Test func malformedAndUnrelatedTextNeverInventsCardAssociation() {
        #expect(ProtectedReadOutputParser.reportedCSNs(in: "terminal CSN: 01 02 03 04 05 06 07 08").isEmpty)
        #expect(ProtectedReadOutputParser.reportedCSNs(in: "[+]     CSN: 01 02 03 04 05 06 07 ZZ uid").isEmpty)
        #expect(ProtectedReadOutputParser.reportedCSNs(in: "[+]     CSN: \(csn)  uid") == [csn])
        #expect(ProtectedReadOutputParser.outcome(in: "[!] no tag found") == .unparsed)
    }
}

private final class ProtectedAccessFixtureBundle {}

private final class ProtectedAccessMemorySecrets: KeySecretStore {
    private var values: [UUID: Data] = [:]
    func save(_ data: Data, for id: UUID) throws { values[id] = data }
    func load(for id: UUID) throws -> Data {
        guard let value = values[id] else { throw KeySecretStoreError.missing }
        return value
    }
    func delete(for id: UUID) throws { values.removeValue(forKey: id) }
}

@MainActor
private final class ProtectedAccessTransport: DeviceTransport {
    var onOutput: ((Data) -> Void)?
    var onExit: ((Int32) -> Void)?
    var onCommandCompleted: (() -> Void)?
    var onFailure: ((String) -> Void)?
    var onEmulationStarted: (() -> Void)?
    let endpoint: ConnectionEndpoint
    private(set) var protectedCommands: [ProtectedReadCommand] = []

    init(endpoint: ConnectionEndpoint) { self.endpoint = endpoint }
    func availableEndpoints() -> [ConnectionEndpoint] { [endpoint] }
    func connect(executable: URL, endpoint: ConnectionEndpoint) throws {}
    func send(_ command: DeviceCommand) throws {}
    func sendProtectedRead(_ command: ProtectedReadCommand) throws { protectedCommands.append(command) }
    func disconnect() {}
    func complete(_ output: String) {
        onOutput?(Data(output.utf8))
        onCommandCompleted?()
    }
}
