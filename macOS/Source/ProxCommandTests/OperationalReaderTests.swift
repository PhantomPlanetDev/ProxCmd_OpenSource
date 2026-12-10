import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct OperationalReaderTests {
    private let endpoint = ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem-fixture")

    private func fixture(_ name: String) throws -> String {
        let url = try #require(Bundle(for: OperationalReaderFixtureBundle.self)
            .url(forResource: name, withExtension: "txt"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func connection(route: ConnectionClientRoute, transport: OperationalReaderTransport) -> ConnectionModel {
        ConnectionModel(transport: transport,
                        clientURL: URL(fileURLWithPath: "/usr/bin/true"),
                        initialRoute: route, automaticallyConnect: false)
    }

    private func connected(_ route: ConnectionClientRoute, version: String) ->
        (ConnectionModel, OperationalReaderTransport) {
        let transport = OperationalReaderTransport(endpoint: endpoint)
        let model = connection(route: route, transport: transport)
        model.connect()
        transport.complete(version)
        return (model, transport)
    }

    @Test func allReadersRouteReadTerminalAndEmulationThroughTheirOwnSession() throws {
        let cases: [(ConnectionClientRoute, String, String)] = [
            (.proxmark5, "pm5-hw-version-live", "/usr/bin/true"),
            (.proxmark3, "pm3-512-v4.23346-source-derived", "/usr/bin/true"),
            (.iCopyXFlash, "icopy-x-flash-hw-version-unified-live", "/usr/bin/true")
        ]
        for (route, fixtureName, executable) in cases {
            let (model, transport) = connected(route, version: try fixture(fixtureName))
            #expect(model.status == .connected, "Route \(route.rawValue): \(model.errorMessage ?? "none")")
            #expect(model.activeClientVersion == model.deviceProfile?.firmware.clientVersion)
            #expect(model.activeClientVersion != nil)
            #expect(model.operationProfile?.permits(.read) == true)
            #expect(model.operationProfile?.permits(.compare) == true)
            #expect(model.operationProfile?.permits(.terminal) == true)
            #expect(model.operationProfile?.permits(.keys) == true)
            #expect(model.operationProfile?.permits(.emulate) == true)
            #expect(model.operationProfile?.permits(.controlledWrite) == true)
            #expect(transport.executable?.path == executable)

            model.execute(.hfSearch)
            transport.complete(try fixture("iclass-hf-search-live"))
            #expect(model.scanResult?.technology == "iCLASS / PicoPass")
            #expect(model.canReadCard)
            model.readCard()
            #expect(transport.sentCommands.last == .iclassInfo)
            transport.complete(try fixture("iclass-info-live"))
            #expect(model.cardRead.result != nil)
            #expect(model.canUseTerminal)
            try model.executeTerminal("hw version")
            #expect(transport.terminalCommands == ["hw version"])
            transport.complete("[+] version\n")
            #expect(!model.terminalCommandActive)
            #expect(throws: TerminalCommandError.self) {
                try model.executeTerminal("lf t55xx write -b 1 -d 00000000")
            }

            let emulation = try EmulationCommand(identifier: "0102030405")
            try model.startEmulation(emulation)
            #expect(transport.emulationCommands == [emulation])
            transport.onEmulationStarted?()
            try model.stopEmulation()
            #expect(transport.emulationStopCount == 1)
            model.disconnect()
            #expect(model.activeClientVersion == nil)
        }
    }

    @Test func switchingReadersReconnectsTheSameClientToTheSelectedRoute() throws {
        let transport = OperationalReaderTransport(endpoint: endpoint)
        let model = connection(route: .proxmark5, transport: transport)
        model.connect()
        transport.complete(try fixture("pm5-hw-version-live"))
        #expect(model.status == .connected)
        #expect(model.activeRoute == .proxmark5)
        #expect(transport.executable?.path == "/usr/bin/true")
        model.disconnect()
        #expect(transport.executable == nil)

        model.selectedRoute = .proxmark3
        model.connect()
        transport.complete(try fixture("pm3-512-v4.23346-source-derived"))
        #expect(model.status == .connected)
        #expect(model.activeRoute == .proxmark3)
        #expect(transport.executable?.path == "/usr/bin/true")
        #expect(model.deviceProfile?.hardware.displayName == "Proxmark3")
        #expect(model.activeEndpoint == endpoint)
        model.disconnect()

        model.selectedRoute = .iCopyXFlash
        model.connect()
        transport.complete(try fixture("icopy-x-flash-hw-version-unified-live"))
        #expect(model.status == .connected)
        #expect(model.activeRoute == .iCopyXFlash)
        #expect(transport.executable?.path == "/usr/bin/true")
        #expect(model.deviceProfile?.hardware.displayName == "iCopy-X Flash")
        #expect(model.activeEndpoint == endpoint)
    }

    @Test func manualPM5DevelopmentAndUnknownBuildsKeepReaderOperations() throws {
        let original = try fixture("pm5-hw-version-live")
        for version in ["v4.23346-300-gabc123def-suspect", "custom-user-build"] {
            let output = original.replacingOccurrences(of: "v4.21611-1714-gf76ae2b3f-suspect",
                                                       with: version)
            let (model, transport) = connected(.proxmark5, version: output)
            #expect(model.status == .connected)
            #expect(model.operationProfile == DeviceOperationProfiles.proxmark5)
            #expect(model.canExecute)
            #expect(FirmwareCatalog.local.approvedUpdate == nil)
            model.execute(.hfSearch)
            #expect(transport.sentCommands.contains(.hfSearch))
            transport.complete(try fixture("iclass-hf-search-live"))
            #expect(model.scanResult?.technology == "iCLASS / PicoPass")
            try model.executeTerminal("hw version")
            #expect(transport.terminalCommands == ["hw version"])
            transport.complete("[+] version\n")
            model.disconnect()
        }
    }

    @Test func actualPM5ClientProtocolMismatchHasSpecificFailure() {
        let transport = OperationalReaderTransport(endpoint: endpoint)
        let model = connection(route: .proxmark5, transport: transport)
        model.connect()
        transport.onOutput?(Data("Capabilities structure version sent by Proxmark3 is not the one expected by this client! (v13 != v11)\n".utf8))
        transport.onExit?(1)
        #expect(model.status == .failed)
        #expect(model.errorMessage?.contains("different protocol versions") == true)
        #expect(model.operationProfile == nil)
    }

    @Test func scanOnlyLibrarySaveKeepsRawEvidenceAndReaderProvenance() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = CardLibrary(store: CardLibraryStore(rootURL: root))
        let raw = try fixture("iclass-hf-search-live")
        let scan = try #require(ScanResultParser.parse(raw, command: .hfSearch))
        let profile = try #require(DeviceProfileParser.parse(try fixture("icopy-x-flash-hw-version-live"),
            endpoint: endpoint, expectedFamily: .iCopyX))
        let saved = try library.save(name: "Scan only", formFactor: "Card", scan: scan, profile: profile)
        #expect(saved.identity.identifier == scan.primaryIdentifier)
        #expect(saved.scanRawOutput == raw)
        #expect(saved.readRawOutput.isEmpty)
        #expect(saved.readInformation == nil)
        #expect(saved.provenanceEvents.map(\.family) == [.iCopyX])
        #expect(saved.provenanceEvents.map(\.role) == [.scan])
        let reopened = try #require(CardLibraryStore(rootURL: root).load().first)
        #expect(reopened.scanRawOutput == raw)
        #expect(reopened.readRawOutput.isEmpty)
        #expect(reopened.provenanceEvents.map(\.role) == [.scan])
    }

    @Test func memoryAndFpgaEvidenceFailClosed() throws {
        let small = try fixture("pm3-256-v4.23346-source-derived")
        let compatible = try fixture("pm3-512-v4.23346-source-derived")
        #expect(DeviceProfileParser.parse(small, endpoint: endpoint, expectedFamily: .proxmark3) == nil)
        #expect(DeviceProfileParser.parse(compatible.replacingOccurrences(of: "fpga_pm3_hf.ncd",
            with: "fpga_icopyx_hf.ncd"), endpoint: endpoint, expectedFamily: .proxmark3) == nil)
        #expect(DeviceProfileParser.parse(compatible.replacingOccurrences(of: "512 KB",
            with: "Unknown"), endpoint: endpoint, expectedFamily: .proxmark3) == nil)
        let profile = try #require(DeviceProfileParser.parse(compatible, endpoint: endpoint,
            expectedFamily: .proxmark3))
        #expect(profile.hardware.displayName == "Proxmark3")
        #expect(profile.hardware.hasSupportedPM3Memory)
        #expect(profile.hardware.fpga == "fpga_pm3_hf.ncd")
        #expect(!profile.isFirmwareManagementEligible)
    }

    @Test func compatiblePM3HardwareSharesProductProfileWithoutMergingPhysicalHistory() throws {
        let base = try fixture("pm3-512-v4.23346-source-derived")
        let firstOutput = base + "\n --= Processor Unique ID: 0x0102030405060708090A0B0C\n"
        let secondOutput = base + "\n --= Processor Unique ID: 0x0C0B0A090807060504030201\n"
        let first = try #require(DeviceProfileParser.parse(firstOutput, endpoint: endpoint,
            expectedFamily: .proxmark3))
        let second = try #require(DeviceProfileParser.parse(secondOutput, endpoint: endpoint,
            expectedFamily: .proxmark3))
        #expect(first.hardware.displayName == "Proxmark3")
        #expect(second.hardware.displayName == "Proxmark3")
        #expect(DeviceOperationProfiles.profile(for: first) == DeviceOperationProfiles.proxmark3)
        #expect(DeviceOperationProfiles.profile(for: second) == DeviceOperationProfiles.proxmark3)
        #expect(first.hardware.uniqueIdentifier != second.hardware.uniqueIdentifier)
    }

    @Test func allReadersUseThePrimaryRuntime() throws {
        let pm5 = try #require(ClientLocation.bundledURL)
        let pm3 = try #require(ClientLocation.proxmark3URL)
        #expect(pm5 == pm3)
        #expect(FileManager.default.isExecutableFile(atPath: pm3.path))
        let pm3Root = pm3.deletingLastPathComponent()
        #expect(FileManager.default.fileExists(atPath: pm3Root.appending(path: "resources").path))
        #expect(FileManager.default.fileExists(atPath: pm3Root.appending(path: "dictionaries").path))
    }
}

private final class OperationalReaderFixtureBundle {}

@MainActor
private final class OperationalReaderTransport: DeviceTransport {
    var onOutput: ((Data) -> Void)?
    var onExit: ((Int32) -> Void)?
    var onCommandCompleted: (() -> Void)?
    var onFailure: ((String) -> Void)?
    var onEmulationStarted: (() -> Void)?
    let endpoint: ConnectionEndpoint
    private(set) var executable: URL?
    private(set) var sentCommands: [DeviceCommand] = []
    private(set) var terminalCommands: [String] = []
    private(set) var emulationCommands: [EmulationCommand] = []
    private(set) var emulationStopCount = 0

    init(endpoint: ConnectionEndpoint) { self.endpoint = endpoint }
    func availableEndpoints() -> [ConnectionEndpoint] { [endpoint] }
    func connect(executable: URL, endpoint: ConnectionEndpoint) throws { self.executable = executable }
    func send(_ command: DeviceCommand) throws { sentCommands.append(command) }
    func sendTerminal(_ command: String) throws { terminalCommands.append(command) }
    func startEmulation(_ command: EmulationCommand) throws { emulationCommands.append(command) }
    func stopEmulation() throws { emulationStopCount += 1 }
    func disconnect() { executable = nil }

    func complete(_ output: String) {
        onOutput?(Data(output.utf8))
        onCommandCompleted?()
    }
}
