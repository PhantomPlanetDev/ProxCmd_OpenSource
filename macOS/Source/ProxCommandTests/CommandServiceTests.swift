import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct CommandServiceTests {
    @Test func catalogContainsOnlyApprovedCommands() {
        #expect(DeviceCommand.allCases.map(\.pm5Command) == ["hw version", "hf search", "lf search", "hf iclass info", "hf iclass dump --ns", "hf 14a info", "lf em 410x reader"])
        #expect(Set(DeviceCommand.allCases.map(\.id)).count == 7)
        #expect(DeviceCommand.allCases.allSatisfy { $0.risk == .readOnly })
        #expect(DeviceCommand.hfSearch.category == .scan)
        #expect(DeviceCommand.lfSearch.displayName == "LF Scan")
    }

    @Test func endpointKeepsTransportSeparateFromAddress() {
        #expect(ConnectionTransport.allCases.map(\.rawValue) == ["USB", "BLE", "WI-FI", "SIMULATED"])
        let usb = ConnectionEndpoint(transport: .usb, address: "device")
        let ble = ConnectionEndpoint(transport: .ble, address: "device")
        let simulated = ConnectionEndpoint(transport: .simulated, address: "device")
        #expect(usb != ble)
        #expect(usb != simulated)
    }

    @Test func exactlyOneEndpointConnectsAutomatically() {
        let backend = TestTransport()
        let model = ConnectionModel(transport: backend, clientURL: URL(fileURLWithPath: "/usr/bin/false"))
        #expect(model.selectedAddress == backend.endpoint.address)
        #expect(backend.connectCount == 1)
        #expect(backend.commands == [.version])
        backend.onOutput?(Data(TestTransport.pm5Output.utf8))
        backend.onCommandCompleted?()
        #expect(model.status == .connected)
        #expect(model.deviceProfile?.hardware.isProxmark5 == true)
    }

    @Test func multipleEndpointsConnectFirstAndAllowManualSwitch() {
        let first = ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem1")
        let second = ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem2")
        let backend = TestTransport(endpoints: [first, second])
        let model = ConnectionModel(transport: backend, clientURL: URL(fileURLWithPath: "/usr/bin/false"))
        #expect(model.selectedAddress == first.address)
        #expect(backend.connectCount == 1)
        #expect(backend.commands == [.version])
        backend.onOutput?(Data(TestTransport.pm5Output.utf8))
        backend.onCommandCompleted?()
        model.selectedAddress = second.address
        model.switchEndpoint()
        #expect(backend.connectedEndpoint == second)
        #expect(backend.commands == [.version, .version])
    }

    @Test func pairedCalloutAndTTYNodesAreOneAutomaticCandidate() {
        let tty = ConnectionEndpoint(transport: .usb, address: "/dev/tty.usbmodem2101")
        let callout = ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem2101")
        let backend = TestTransport(endpoints: [tty, callout])
        let model = ConnectionModel(transport: backend, clientURL: URL(fileURLWithPath: "/usr/bin/false"))
        #expect(model.endpoints == [callout])
        #expect(model.selectedAddress == callout.address)
        #expect(backend.connectedEndpoint == callout)
        #expect(backend.connectCount == 1)
        #expect(backend.commands == [.version])
    }

    @Test func noEndpointWaitsWithoutConnecting() {
        let backend = TestTransport(endpoints: [])
        let model = ConnectionModel(transport: backend, clientURL: URL(fileURLWithPath: "/usr/bin/false"))
        #expect(model.endpoints.isEmpty)
        #expect(model.selectedAddress.isEmpty)
        #expect(backend.connectCount == 0)
        #expect(model.status == .disconnected)
    }

    @Test func scansReuseSessionAndBlockOverlappingCommands() {
        let backend = TestTransport()
        let model = ConnectionModel(transport: backend, clientURL: URL(fileURLWithPath: "/usr/bin/false"), automaticallyConnect: false)
        model.execute(.hfSearch)
        #expect(backend.commands.isEmpty)
        model.connect()
        #expect(model.activeEndpoint == backend.endpoint)
        #expect(backend.commands == [.version])
        backend.onOutput?(Data(TestTransport.pm5Output.utf8))
        model.execute(.hfSearch)
        #expect(backend.commands == [.version])
        backend.onCommandCompleted?()
        model.execute(.hfSearch)
        model.execute(.lfSearch)
        model.refreshDevice()
        #expect(backend.commands == [.version, .hfSearch])
        backend.onOutput?(Data("No known tags found\n".utf8))
        #expect(model.scanOutput == "No known tags found\n")
        backend.onCommandCompleted?()
        #expect(model.canExecute)
        #expect(model.scanStatus == "Finished")
        model.execute(.lfSearch)
        #expect(backend.commands == [.version, .hfSearch, .lfSearch])
        #expect(model.scanOutput.isEmpty)
        #expect(backend.connectCount == 1)
        model.disconnect()
        #expect(model.scanStatus == "Interrupted")
        #expect(model.activeEndpoint == nil)
        #expect(!model.canExecute)
        #expect(model.readOnlyMode)
    }

    @Test func completedScanRetainsFullOutputAndClearsStaleResults() {
        let backend = TestTransport()
        let model = ConnectionModel(transport: backend, clientURL: URL(fileURLWithPath: "/usr/bin/false"), automaticallyConnect: false)
        model.connect()
        backend.onOutput?(Data(TestTransport.pm5Output.utf8))
        backend.onCommandCompleted?()
        model.execute(.hfSearch)
        let raw = String(repeating: "[=] progress\n", count: 25_000)
            + "[!] No known/supported 13.56 MHz tags found\n"
        backend.onOutput?(Data(raw.utf8))
        model.clearScanOutput()
        #expect(model.scanOutput == raw)
        #expect(model.scanResult == nil)
        backend.onCommandCompleted?()
        #expect(model.scanResult?.detection == .notDetected)
        #expect(model.scanResult?.rawOutput == raw)
        model.refreshDevice()
        backend.onOutput?(Data(TestTransport.pm5Output.utf8))
        backend.onCommandCompleted?()
        #expect(model.scanResult?.rawOutput == raw)
        model.execute(.lfSearch)
        #expect(model.scanResult == nil)
        backend.onOutput?(Data("incomplete\n".utf8))
        model.disconnect()
        #expect(model.scanResult == nil)
        #expect(model.scanOutput == "incomplete\n")
    }

    @Test func readCardRequiresExplicitRequestAndCurrentIClassScan() {
        let backend = TestTransport()
        let model = ConnectionModel(transport: backend, clientURL: URL(fileURLWithPath: "/usr/bin/false"), automaticallyConnect: false)
        model.readCard()
        #expect(backend.commands.isEmpty)
        model.connect()
        backend.onOutput?(Data(TestTransport.pm5Output.utf8))
        backend.onCommandCompleted?()
        model.readCard()
        #expect(backend.commands == [.version])
        model.execute(.hfSearch)
        backend.onOutput?(Data("[+] iCLASS / Picopass CSN: 70 CF 52 1A FE FF 12 E0\n[+] Valid iCLASS tag / PicoPass tag found\n".utf8))
        backend.onCommandCompleted?()
        #expect(model.canReadCard)
        #expect(backend.commands == [.version, .hfSearch])
        model.readCard()
        model.readCard()
        model.execute(.hfSearch)
        #expect(backend.commands == [.version, .hfSearch, .iclassInfo])
        backend.onOutput?(Data("[=] --- Tag Information -------------------------------------\n[+] CSN: 70 CF 52 1A FE FF 12 E0 uid\n".utf8))
        backend.onCommandCompleted?()
        #expect(model.cardRead.result?.csn == "70 CF 52 1A FE FF 12 E0")
        #expect(model.scanResult?.primaryIdentifier == "70 CF 52 1A FE FF 12 E0")
        #expect(backend.connectCount == 1)
        model.readCard()
        backend.onOutput?(Data("[=] --- Tag Information -------------------------------------\n[+] CSN: 00 00 00 00 00 00 00 01 uid\n".utf8))
        backend.onCommandCompleted?()
        #expect(model.scanResult == nil)
        #expect(model.cardRead.result?.csn == "00 00 00 00 00 00 00 01")
        #expect(!model.canReadCard)
        #expect(model.cardRead.message == "Card changed. Run HF Scan again.")
        model.disconnect()
        model.connect()
        backend.onOutput?(Data(TestTransport.pm5Output.utf8))
        backend.onCommandCompleted?()
        #expect(!model.canReadCard)
        model.readCard()
        #expect(backend.commands.last == .version)
        model.disconnect()
    }

    @Test func transportFailureEndsScan() {
        let backend = TestTransport()
        let model = ConnectionModel(transport: backend, clientURL: URL(fileURLWithPath: "/usr/bin/false"), automaticallyConnect: false)
        model.connect()
        backend.onOutput?(Data(TestTransport.pm5Output.utf8))
        backend.onCommandCompleted?()
        model.execute(.lfSearch)
        backend.onFailure?("Disconnected")
        #expect(model.status == .failed)
        #expect(model.activeCommand == nil)
        #expect(model.scanStatus == "Interrupted")
        #expect(backend.disconnectCount > 0)
    }

    @Test func scanSelectsSupportedReadAndRejectsChangedIdentifier() {
        let backend = TestTransport()
        let model = ConnectionModel(transport: backend, clientURL: URL(fileURLWithPath: "/usr/bin/false"), automaticallyConnect: false)
        model.connect()
        backend.onOutput?(Data(TestTransport.pm5Output.utf8))
        backend.onCommandCompleted?()
        model.execute(.hfSearch)
        backend.onOutput?(Data("[+] UID: 04 11 22 33 44 55 66 ( double )\n[+] Valid ISO 14443-A tag found\n".utf8))
        backend.onCommandCompleted?()
        #expect(model.canReadCard)
        model.readCard()
        #expect(backend.commands.last == .iso14443AInfo)
        backend.onOutput?(Data("[=] ---------- ISO14443-A Information ----------\n[+] UID: 04 11 22 33 44 55 67 ( double )\n[+] ATQA: 00 44\n[+] SAK: 00 [2]\n".utf8))
        backend.onCommandCompleted?()
        #expect(model.scanResult == nil)
        #expect(model.basicRead.message == "Card changed. Run Scan again.")
        #expect(!model.canReadCard)
        model.readCard()
        #expect(backend.commands.last == .iso14443AInfo)
    }

    @Test func deviceInfoRequiresFreshFirmwareResponse() {
        let backend = TestTransport()
        let model = ConnectionModel(transport: backend, clientURL: URL(fileURLWithPath: "/usr/bin/false"), automaticallyConnect: false)
        model.connect()
        backend.onOutput?(Data(TestTransport.pm5Output.utf8))
        backend.onCommandCompleted?()
        model.refreshDevice()
        backend.onCommandCompleted?()
        #expect(model.status == .failed)
    }

    @Test func clientBackendRejectsUnverifiedWirelessEndpoints() throws {
        let backend = ClientProcess()
        for transport in [ConnectionTransport.ble, .wifi] {
            #expect(throws: (any Error).self) {
                try backend.connect(executable: URL(fileURLWithPath: "/usr/bin/false"),
                                    endpoint: ConnectionEndpoint(transport: transport, address: "device"))
            }
        }
    }
}

@MainActor
private final class TestTransport: DeviceTransport {
    var onOutput: ((Data) -> Void)?
    var onExit: ((Int32) -> Void)?
    var onCommandCompleted: (() -> Void)?
    var onFailure: ((String) -> Void)?
    static let pm5Output = """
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
    let endpoint: ConnectionEndpoint
    private let available: [ConnectionEndpoint]
    var commands: [DeviceCommand] = []
    var connectCount = 0
    var disconnectCount = 0
    var connectedEndpoint: ConnectionEndpoint?

    init(endpoints: [ConnectionEndpoint] = [ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem-test")]) {
        available = endpoints
        endpoint = endpoints.first ?? ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem-test")
    }

    func availableEndpoints() -> [ConnectionEndpoint] { available }
    func connect(executable: URL, endpoint: ConnectionEndpoint) throws {
        connectCount += 1
        connectedEndpoint = endpoint
    }
    func send(_ command: DeviceCommand) throws { commands.append(command) }
    func disconnect() { disconnectCount += 1 }
}
