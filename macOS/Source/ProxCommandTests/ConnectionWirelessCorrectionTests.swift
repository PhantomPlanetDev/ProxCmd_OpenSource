import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct ConnectionWirelessCorrectionTests {
    @Test func automatedClientCannotOpenPhysicalUSBAndProductionRemainsAllowed() {
        let endpoint = ConnectionEndpoint(transport: .usb, address: "/dev/cu.fixture")
        #expect(!AutomaticConnectionPolicy.allowsClientConnection(endpoint: endpoint, automatedTestHost: true,
            physicalUSBAddresses: [endpoint.address]))
        #expect(AutomaticConnectionPolicy.allowsClientConnection(endpoint: endpoint, automatedTestHost: false,
            physicalUSBAddresses: [endpoint.address]))
        #expect(AutomaticConnectionPolicy.allowsClientConnection(endpoint: .init(transport: .usb, address: "/dev/nonexistent"),
            automatedTestHost: true, physicalUSBAddresses: [endpoint.address]))
    }

    private func preparedRegistry(_ root: URL) throws -> (ReaderClientRegistry, PreparedFirmwareClient) {
        let directory = root.appending(path: "clients/prepared")
        try FileManager.default.createDirectory(at: directory.appending(path: "resources"), withIntermediateDirectories: true)
        let source = FirmwareSourceIdentity(repository: FirmwareSourceIdentity.supported.repository,
            tag: "v4.23346", revision: "256f30f0fa7cb2fe84588f3d7ceb5eb3571a3363", platform: "PM5")
        let output = "Client: Iceman/HEAD/v4.23346-93-g256f30f0f-suspect 2026-10-02 00:00:00 615c10b21"
        let executable = directory.appending(path: "proxmark3")
        try ("#!/bin/sh\nprintf '%s\\n' '" + output + "'\n").write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let manifest = PreparedFirmwareClientManifest(source: source, version: "v4.23346", sourceChecksum: "615c10b21",
            executableHash: try LocalFirmwareManifest.sha256(of: executable),
            resourcesHash: try LocalFirmwareManifest.sha256(of: directory.appending(path: "resources")),
            buildOutput: output, bwmHostBuild: true, trackedSourceClean: true, capabilitiesVersion: 13)
        try JSONEncoder().encode(manifest).write(to: directory.appending(path: "client-manifest.json"))
        return (ReaderClientRegistry(file: root.appending(path: "bindings.json"),
            clients: PreparedFirmwareClientStore(root: root.appending(path: "clients"), approvedSources: [source])),
            PreparedFirmwareClient(directory: directory, manifest: manifest))
    }

    private func pm5Output() throws -> String {
        let file = try #require(Bundle(for: WirelessCorrectionBundle.self).url(forResource: "pm5-hw-version-live", withExtension: "txt"))
        return try String(contentsOf: file, encoding: .utf8).replacingOccurrences(of: "v4.21611-1714-gf76ae2b3f-suspect", with: "v4.23346-93-g256f30f0f-suspect").replacingOccurrences(of: "Iceman/master/release (git)-suspect", with: "Iceman/HEAD/v4.23346-93-g256f30f0f-suspect").replacingOccurrences(of: "0cf15dcf2", with: "615c10b21")
    }

    @Test func verifiedReaderBindingPersistsAndRejectsChangedExecutable() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let (registry, client) = try preparedRegistry(root)
        #expect(registry.preparedClients().count == 1)
        let profile = try #require(DeviceProfileParser.parse(pm5Output(), endpoint: .init(transport: .usb, address: "/dev/cu.fixture"), expectedFamily: .proxmark5))
        try registry.record(profile: profile, serial: "fixture-serial", executable: client.executable)
        #expect(registry.boundClient(serial: "fixture-serial")?.executable.resolvingSymlinksInPath() == client.executable.resolvingSymlinksInPath())
        let reopened = ReaderClientRegistry(file: registry.file, clients: registry.clients)
        #expect(reopened.bindings().first?.family == .proxmark5)
        #expect(reopened.bindings().first?.firmwareVersion.contains("256f30f0f") == true)
        #expect(reopened.boundClient(serial: "another-reader") == nil)
        try Data("tampered".utf8).write(to: client.executable)
        #expect(reopened.boundClient(serial: "fixture-serial") == nil)
        #expect(reopened.bindings().count == 1)
    }

    @Test func autoConnectRetriesVerifiedCapabilityClientThenIdentifiesPM5() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let (registry, prepared) = try preparedRegistry(root)
        let transport = WirelessCorrectionTransport()
        let model = ConnectionModel(transport: transport, clientURL: URL(fileURLWithPath: "/usr/bin/true"),
            automaticallyConnect: true, automaticallyDiscover: false, clientRegistry: registry)
        #expect(transport.executables == ["/usr/bin/true"])
        transport.onOutput?(Data("Capabilities structure version sent by Proxmark3 is not the one expected by this client! (v13 != v11)\n".utf8))
        transport.onExit?(1)
        for _ in 0..<100 where transport.executables.count < 2 { await Task.yield() }
        #expect(transport.executables.last.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath() } == prepared.executable.resolvingSymlinksInPath())
        transport.onOutput?(Data(try pm5Output().utf8))
        transport.onCommandCompleted?()
        #expect(model.status == .connected)
        #expect(model.operationProfile?.family == .proxmark5)
        #expect(model.runtimeClientURL?.resolvingSymlinksInPath() == prepared.executable.resolvingSymlinksInPath())
        #expect(model.activeClientVersion?.contains("256f30f0f") == true)
        #expect(!model.clientIdentityDisplay.contains("unverified"))
        #expect(!model.clientIdentityDisplay.contains("-suspect"))
        #expect(model.clientIdentityDisplay.contains("Development Build"))
        #expect(model.clientIdentityDisplay.contains("r13"))
        #expect(model.activeClientCapabilitiesVersion == 13)
        #expect(model.firmwareCapabilitiesVersion == 13)
        #expect(transport.commands == [.version, .version])
        model.disconnect()
    }

    @Test func unavailableMatchingClientFailsClosedWithScopedEvidence() {
        let transport = WirelessCorrectionTransport()
        let model = ConnectionModel(transport: transport, clientURL: URL(fileURLWithPath: "/usr/bin/true"),
            automaticallyConnect: true, automaticallyDiscover: false)
        transport.onOutput?(Data("Capabilities structure version sent by Proxmark3 is not the one expected by this client! (v13 != v11)\n".utf8))
        transport.onExit?(1)
        #expect(model.status == .failed && !model.canExecute)
        #expect(model.deviceProfile == nil)
        #expect(model.connectionFailure?.rawOutput.contains("v13 != v11") == true)
        #expect(model.connectionFailure?.executable == "/usr/bin/true")
        #expect(transport.commands == [.version])
    }

    @Test func manualWiFiCanConnectWithoutProvisioningOrAutomaticConnection() async throws {
        let transport = WirelessCorrectionTransport()
        let model = ConnectionModel(transport: transport, clientURL: URL(fileURLWithPath: "/usr/bin/true"),
            automaticallyConnect: false, automaticallyDiscover: false)
        model.selectedRoute = .proxmark5
        model.selectedConnection = .wifi
        model.wifiAddress = "pm5.local"
        #expect(model.canConnect)
        model.connect()
        for _ in 0..<100 where transport.endpoint?.transport != .wifi { await Task.yield() }
        #expect(transport.endpoint?.processAddress == "tcp:pm5.local:7777")
        #expect(transport.commands == [.version])
        transport.onOutput?(Data(try pm5Output().utf8))
        transport.onCommandCompleted?()
        #expect(model.status == .connected && model.activeEndpoint?.transport == .wifi, "\(model.errorMessage ?? model.status.rawValue)")
        model.disconnect()
        model.wifiAddress = "pm5.local;command"
        #expect(model.manualWiFiEndpoint == nil)
        model.wifiAddress = "192.168.1.2"
        #expect(model.manualWiFiEndpoint?.address == "192.168.1.2:7777")
    }

    @Test func recentWiFiHostsSaveOnlyAfterVerifiedConnectionAndRemainSelectable() async throws {
        let suite = "community-wifi-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let transport = WirelessCorrectionTransport()
        let model = ConnectionModel(transport: transport, clientURL: URL(fileURLWithPath: "/usr/bin/true"),
            automaticallyConnect: false, automaticallyDiscover: false, transportPreferences: defaults)
        model.selectedRoute = .proxmark5
        model.selectedConnection = .wifi
        model.wifiAddress = "pm5.local"
        model.connect()
        for _ in 0..<100 where transport.endpoint == nil { await Task.yield() }
        #expect(model.recentWiFiHosts.isEmpty)
        transport.onOutput?(Data(try pm5Output().utf8))
        transport.onCommandCompleted?()
        #expect(model.status == .connected)
        #expect(model.recentWiFiHosts == ["pm5.local"])
        #expect(defaults.stringArray(forKey: "recentBWMWiFiHosts") == ["pm5.local"])
        #expect(defaults.dictionaryRepresentation().keys.allSatisfy { !$0.lowercased().contains("password") })
        model.disconnect()
        let reopened = ConnectionModel(transport: WirelessCorrectionTransport(), clientURL: URL(fileURLWithPath: "/usr/bin/true"),
            automaticallyConnect: false, automaticallyDiscover: false, transportPreferences: defaults)
        reopened.selectRecentWiFiHost("pm5.local")
        #expect(reopened.wifiAddress == "pm5.local")
        #expect(reopened.manualWiFiEndpoint?.processAddress == "tcp:pm5.local:7777")
    }

    @Test func wifiErrorsExplainRefusalReachabilityAndTimeout() {
        #expect(WiFiConnectionFailure.message(for: "Connection refused").contains("refused"))
        #expect(WiFiConnectionFailure.message(for: "Client exited", evidence: "host unreachable").contains("cannot be reached"))
        #expect(WiFiConnectionFailure.message(for: "timed out").contains("did not respond"))
    }

    @Test func disconnectedFirmwareTargetRetainsChoiceAndPositiveFamiliesSwitchIndependently() {
        for target in FirmwareManagerTarget.allCases {
            #expect(target.following(nil) == target)
            #expect(target.following(.unknown) == target)
            #expect(target.following(.proxmark5) == .pm5)
            #expect(target.following(.proxmark3) == .pm3)
            #expect(target.following(.proxmark3Easy) == .pm3Easy)
            #expect(target.following(.iCopyX) == .icopy)
            #expect(target.canPrepare == (target == .pm5))
        }
    }

    @Test func capturedBlocksSurviveLibraryReloadAndReachEveryComparisonFilter() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CardLibraryStore(rootURL: root)
        let first = SavedCard(id: UUID(), name: "First", formFactor: "Fob",
            identity: PhysicalCardIdentity(technology: "iCLASS / PicoPass", frequency: .hf, identifier: "70 CF 52 1A FE FF 12 E0"),
            scanRawOutput: "scan", readRawOutput: "read", createdAt: .now, lastSeenAt: .now)
        var second = first
        second = SavedCard(id: UUID(), name: "Second", formFactor: "Fob", identity: first.identity,
            scanRawOutput: "scan", readRawOutput: "read", createdAt: .now, lastSeenAt: .now)
        try store.save(first)
        try store.save(second)
        let captures = DeepCaptureStore(libraryRootURL: root)
        for (card, value) in [(first, UInt8(1)), (second, UInt8(2))] {
            try captures.save(DeepCapture(id: UUID(), technology: card.identity.technology,
                physicalIdentifier: card.identity.identifier, commandID: DeviceCommand.iclassDump.id,
                captureType: "Block memory", authenticated: false, coverage: .partial,
                regions: [DeepCaptureRegion(address: 6, bytes: Array(repeating: value, count: 8))],
                readerFamily: .proxmark5, timestamp: .now, rawOutput: "block evidence"), for: card)
        }
        let library = CardLibrary(store: CardLibraryStore(rootURL: root))
        #expect(library.cards.count == 2)
        let compared = try library.compare(first, second, leftDump: nil, rightDump: nil)
        #expect(compared.fields.first { $0.name == "Block 6" }?.assessment == .different)
        #expect(ComparisonPresentation.fields(compared, differencesOnly: true).contains { $0.name == "Block 6" })
        let historical = SavedCard(id: UUID(), name: "Old", formFactor: "Card", identity: first.identity,
            scanRawOutput: "scan", readRawOutput: "", createdAt: .now, lastSeenAt: .now)
        #expect(try captures.load(for: historical).isEmpty)
        let missing = try library.compare(first, historical, leftDump: nil, rightDump: nil)
        #expect(missing.fields.first { $0.name == "Block 6" }?.assessment == .onlyFirst)
    }

    @Test func localBluetoothAliasesPreserveAdvertisedNameAndPeripheralIdentity() throws {
        let suite = "WirelessCorrection-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let transport = WirelessCorrectionTransport()
        let model = ConnectionModel(transport: transport, clientURL: URL(fileURLWithPath: "/usr/bin/true"),
            automaticallyConnect: false, automaticallyDiscover: false, transportPreferences: defaults)
        let id = UUID()
        let peripheral = BWMPeripheral(id: id, name: "Proxmark5", rssi: -47)
        model.setLocalBluetoothAlias("My PM5", for: id)
        #expect(model.bluetoothDisplayName(peripheral).contains("My PM5 · Proxmark5"))
        #expect(model.bluetoothDisplayName(peripheral).contains("-47 dBm"))
        #expect(peripheral.name == "Proxmark5")
        #expect(transport.commands.isEmpty && transport.executables.isEmpty)
        #expect((defaults.dictionary(forKey: "pm5BluetoothLocalAliases") as? [String: String])?[id.uuidString] == "My PM5")
    }
}

private final class WirelessCorrectionBundle {}

@MainActor
private final class WirelessCorrectionTransport: DeviceTransport {
    var onOutput: ((Data) -> Void)?
    var onExit: ((Int32) -> Void)?
    var onCommandCompleted: (() -> Void)?
    var onFailure: ((String) -> Void)?
    var executables: [String] = []
    var commands: [DeviceCommand] = []
    var endpoint: ConnectionEndpoint?
    func availableEndpoints() -> [ConnectionEndpoint] { [.init(transport: .usb, address: "/dev/cu.fixture")] }
    func connect(executable: URL, endpoint: ConnectionEndpoint) throws {
        executables.append(executable.path)
        self.endpoint = endpoint
    }
    func send(_ command: DeviceCommand) throws { commands.append(command) }
    func disconnect() {}
}
