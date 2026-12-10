import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct LiveCardComparisonTests {
    private func fixture(_ name: String) throws -> String {
        let url = try #require(Bundle.main.url(forResource: name, withExtension: "txt"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func connectedSimulation() async throws -> (ConnectionModel, SimulatedDeviceTransport) {
        let names = ["pm5-version", "iclass-scan", "iclass-info", "lf-no-tag", "hf-no-tag"]
        var fixtures: [String: String] = [:]
        for name in names { fixtures[name] = try fixture(name) }
        let transport = SimulatedDeviceTransport(fixtures: fixtures)
        let connection = ConnectionModel(transport: transport,
                                         clientURL: URL(fileURLWithPath: "/usr/bin/true"),
                                         automaticallyConnect: false)
        connection.connect()
        for _ in 0..<30 where connection.status != .connected { await Task.yield() }
        #expect(connection.status == .connected)
        return (connection, transport)
    }

    @Test func freshSavedToLiveComparisonDoesNotPersistObservation() async throws {
        let (connection, transport) = try await connectedSimulation()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = CardLibrary(store: CardLibraryStore(rootURL: root))
        let saved = try library.save(name: "Reference", formFactor: "Card",
                                     scan: try #require(ScanResultParser.parse(fixture("iclass-scan"), command: .hfSearch)),
                                     information: try #require(IClassInfoParser.parse(fixture("iclass-info"))))
        let observed = try await LiveCardComparisonService.observe(frequency: .hf, connection: connection)
        let result = CardComparisonService.compare(saved, observed)
        #expect(result.fields.first { $0.name == "Physical Identifier" }?.assessment == .same)
        #expect(library.cards.count == 1)
        #expect(try CardLibraryStore(rootURL: root).load().count == 1)
        #expect(connection.readOnlyMode)
        #expect(transport.sentCommands == [.version, .hfSearch, .iclassInfo])
        connection.disconnect()
    }

    @Test func noCardDoesNotCreateLiveComparison() async throws {
        let (connection, transport) = try await connectedSimulation()
        transport.scenario = .noTag
        do {
            _ = try await LiveCardComparisonService.observe(frequency: .hf, connection: connection)
            Issue.record("No-tag observation was accepted")
        } catch {
            #expect(error is LiveCardComparisonError)
        }
        #expect(transport.sentCommands == [.version, .hfSearch])
        connection.disconnect()
    }

    @Test func disconnectedReaderFailsBeforeAnyScan() async throws {
        let (connection, transport) = try await connectedSimulation()
        connection.disconnect()
        do {
            _ = try await LiveCardComparisonService.observe(frequency: .lf, connection: connection)
            Issue.record("Disconnected observation was accepted")
        } catch {
            #expect(error is LiveCardComparisonError)
        }
        #expect(transport.sentCommands == [.version])
    }
}
