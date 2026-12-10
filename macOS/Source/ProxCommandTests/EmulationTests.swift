import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct EmulationTests {
    private let profileOutput = """
     [ Proxmark5 ]
     [ Model ]
      Firmware.................. PM5
      External flash............ present
     [ ARM ]
      Bootrom.... Iceman/master/v4.21611-1714-gf76ae2b3f-suspect 2026-09-16 08:46:11 0cf15dcf2
      OS......... Iceman/master/v4.21611-1714-gf76ae2b3f-suspect 2026-09-16 08:46:11 0cf15dcf2
      Compiler... GCC 13.3.1 20240614
     [ Hardware ]
      --= uC: AT32F437
      --= Nonvolatile Program Memory Size: 1024 KB, Used: 355043 bytes (34%)
    """ + "\n"

    private func card(technology: String = "EM410x", identifier: String = "0102030405") -> SavedCard {
        SavedCard(id: UUID(), name: "Entrance Fob", identity: PhysicalCardIdentity(technology: technology,
                                                                                     frequency: .lf,
                                                                                     identifier: identifier),
                  readInformation: nil,
                  basicReadInformation: technology == "EM410x" ? BasicCardInfo(
                    technology: technology, identifier: identifier, identifierLabel: "ID", frequency: .lf,
                    atqa: nil, sak: nil, clock: "RF/64", rawOutput: "read") : nil,
                  scanRawOutput: "scan", readRawOutput: "read",
                  createdAt: Date(), lastSeenAt: Date())
    }

    @Test func emulationCommandRejectsUntrustedIdentifiers() throws {
        #expect(try EmulationCommand(identifier: "0102030405").clientCommand == "lf em 410x sim --id 0102030405")
        #expect(try EmulationCommand(identifier: "0102030405", clock: "RF/32").clientCommand == "lf em 410x sim --id 0102030405 --clk 32")
        for invalid in ["", "0102030405;hw version", "012345678Z", "0102030405 --gap 1"] {
            #expect(throws: EmulationCommandError.self) { try EmulationCommand(identifier: invalid) }
        }
        #expect(throws: EmulationCommandError.self) { try EmulationCommand(identifier: "0102030405", clock: "RF/16") }
        #expect(throws: TerminalCommandError.self) {
            try TerminalCommandPolicy.validate("lf em 410x sim --id 0102030405")
        }
    }

    @Test func sharedServiceGatesCapabilityAndTracksStartStop() {
        let transport = EmulationTransport()
        let connection = ConnectionModel(transport: transport, clientURL: URL(fileURLWithPath: "/usr/bin/false"),
                                         automaticallyConnect: false)
        let service = EmulationService()
        let saved = card()
        #expect(!service.isAvailable(for: saved, connection: connection))
        #expect(service.unavailableReason(for: saved, connection: connection) == "Connect a device that supports this credential's emulation.")
        connection.connect()
        transport.onOutput?(Data(profileOutput.utf8))
        transport.onCommandCompleted?()
        #expect(connection.status == .connected)
        #expect(service.isAvailable(for: saved, connection: connection))
        #expect(!service.isAvailable(for: card(technology: "iCLASS / PicoPass"), connection: connection))
        #expect(service.unavailableReason(for: card(technology: "iCLASS / PicoPass"), connection: connection)?.contains("complete compatible card image") == true)
        service.start(saved, connection: connection)
        #expect(transport.emulationCommands.map(\.identifier) == ["0102030405"])
        #expect(connection.emulationState == .starting)
        #expect(!connection.canExecute)
        transport.onEmulationStarted?()
        #expect(connection.emulationState == .active)
        service.stop(connection: connection)
        #expect(transport.stopCount == 1)
        #expect(connection.emulationState == .stopping)
        transport.onCommandCompleted?()
        service.refresh(connection: connection)
        #expect(connection.emulationState == .idle)
        #expect(service.activeCardID == nil)
    }

    @Test func favoritesPersistWithoutChangingIdentity() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "Favorite-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let library = CardLibrary(store: CardLibraryStore(rootURL: root))
        let scan = ScanResult(frequency: .lf, detection: .detected, technology: "EM410x",
                              primaryIdentifier: "0102030405", identifierLabel: "ID", rawOutput: "scan", command: .lfSearch)
        let read = BasicCardInfo(technology: "EM410x", identifier: "0102030405", identifierLabel: "ID",
                                 frequency: .lf, atqa: nil, sak: nil, clock: nil, rawOutput: "read")
        let saved = try library.save(name: "Fob", formFactor: "Fob", scan: scan, information: read)
        try library.setFavorite(true, for: saved.id)
        let reopened = CardLibrary(store: CardLibraryStore(rootURL: root))
        #expect(reopened.cards.first?.isFavorite == true)
        #expect(reopened.cards.first?.identity == saved.identity)
        let updated = try reopened.save(name: "Renamed", formFactor: "Fob", scan: scan, information: read)
        #expect(updated.id != saved.id)
        #expect(!updated.isFavorite)
        #expect(reopened.cards.count == 2)
        #expect(reopened.cards.first { $0.id == saved.id }?.isFavorite == true)
    }

    @Test func startupFailureDoesNotClaimActiveEmulation() {
        let transport = EmulationTransport()
        let connection = ConnectionModel(transport: transport, clientURL: URL(fileURLWithPath: "/usr/bin/false"),
                                         automaticallyConnect: false)
        connection.connect()
        transport.onOutput?(Data(profileOutput.utf8))
        transport.onCommandCompleted?()
        EmulationService().start(card(), connection: connection)
        transport.onCommandCompleted?()
        #expect(connection.emulationState == .idle)
        #expect(connection.emulationMessage == "Emulation did not start.")
    }

    @Test func onlyVerifiedEM410xReadIsCompatible() {
        let valid = card()
        #expect(EmulationCompatibility.command(for: valid)?.identifier == "0102030405")
        var missingRead = valid
        missingRead.basicReadInformation = nil
        #expect(EmulationCompatibility.command(for: missingRead) == nil)
        #expect(EmulationCompatibility.reason(for: missingRead)?.contains("verified EM410x read") == true)
        var changedRead = valid
        changedRead.basicReadInformation = BasicCardInfo(technology: "EM410x", identifier: "0102030406",
            identifierLabel: "ID", frequency: .lf, atqa: nil, sak: nil, clock: "RF/64", rawOutput: "read")
        #expect(EmulationCompatibility.command(for: changedRead) == nil)
        #expect(EmulationCompatibility.command(for: card(technology: "HID Prox")) == nil)
        #expect(EmulationCompatibility.command(for: card(technology: "ISO 14443-A")) == nil)
        #expect(EmulationCompatibility.command(for: card(technology: "iCLASS / PicoPass")) == nil)
    }

    @Test func quickReadUsesSharedCommandsStaysUnsavedAndCanRestart() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "QuickRead-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let library = CardLibrary(store: CardLibraryStore(rootURL: root))
        let transport = EmulationTransport()
        let connection = ConnectionModel(transport: transport, clientURL: URL(fileURLWithPath: "/usr/bin/false"),
                                         automaticallyConnect: false)
        let quick = QuickReadSession()
        let service = EmulationService()
        connection.connect()
        transport.onOutput?(Data(profileOutput.utf8))
        transport.onCommandCompleted?()
        quick.open()
        quick.scan(.lf, connection: connection)
        #expect(transport.commands == [.version, .lfSearch])
        transport.onOutput?(Data("[usb|script] pm5 --> lf search\n[+] EM 410x ID 0102030405\n[+] Valid EM410x ID found!\n".utf8))
        transport.onCommandCompleted?()
        quick.advance(connection: connection)
        #expect(transport.commands.last == .em410xReader)
        transport.onOutput?(Data("[usb|script] pm5 --> lf em 410x reader\n[+] EM 410x ID 0102030405\n[+] EM410x ( RF/64 )\n".utf8))
        transport.onCommandCompleted?()
        quick.advance(connection: connection)
        let readCard = try #require(quick.card)
        #expect(quick.needsLeaveWarning)
        #expect(quick.leaveState(emulationState: .idle) == .unsaved)
        #expect(library.cards.isEmpty)
        #expect(service.isAvailable(for: readCard, connection: connection))
        #expect(transport.emulationCommands.isEmpty)
        service.start(readCard, connection: connection)
        transport.onEmulationStarted?()
        #expect(connection.emulationState == .active)
        #expect(quick.leaveState(emulationState: connection.emulationState) == .active)
        service.stop(connection: connection)
        #expect(transport.stopCount == 1)
        transport.onCommandCompleted?()
        service.refresh(connection: connection)
        #expect(connection.emulationState == .idle)
        #expect(quick.card?.id == readCard.id)
        service.start(readCard, connection: connection)
        #expect(transport.emulationCommands.count == 2)
        transport.onEmulationStarted?()
        connection.disconnect()
        service.refresh(connection: connection)
        #expect(connection.emulationState == .idle)
        #expect(service.activeCardID == nil)
        #expect(quick.card?.id == readCard.id)
        let saved = try quick.save(name: "Fob", formFactor: "Fob", customFormFactor: "", library: library)
        #expect(!quick.needsLeaveWarning)
        #expect(quick.leaveState(emulationState: .idle) == .clear)
        #expect(library.cards.count == 1)
        #expect(saved.identity == readCard.identity)
        _ = try quick.save(name: "Fob", formFactor: "Fob", customFormFactor: "", library: library)
        #expect(library.cards.count == 1)
        quick.close()
        #expect(quick.card == nil)
        #expect(library.cards.count == 1)
    }

    @Test func quickReadCancelAndLeaveAreExplicitStateChanges() {
        let quick = QuickReadSession()
        quick.open()
        #expect(quick.isOpen)
        #expect(quick.card == nil)
        #expect(quick.leaveState(emulationState: .idle) == .clear)
        quick.close()
        #expect(!quick.isOpen)
    }
}

@MainActor
private final class EmulationTransport: DeviceTransport {
    var onOutput: ((Data) -> Void)?
    var onExit: ((Int32) -> Void)?
    var onCommandCompleted: (() -> Void)?
    var onFailure: ((String) -> Void)?
    var onEmulationStarted: (() -> Void)?
    var emulationCommands: [EmulationCommand] = []
    var commands: [DeviceCommand] = []
    var stopCount = 0

    func availableEndpoints() -> [ConnectionEndpoint] {
        [ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem-test")]
    }
    func connect(executable: URL, endpoint: ConnectionEndpoint) throws { }
    func send(_ command: DeviceCommand) throws { commands.append(command) }
    func startEmulation(_ command: EmulationCommand) throws { emulationCommands.append(command) }
    func stopEmulation() throws { stopCount += 1 }
    func disconnect() { }
}
