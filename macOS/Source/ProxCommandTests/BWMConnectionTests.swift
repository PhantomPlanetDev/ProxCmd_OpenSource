import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct BWMConnectionTests {
    @Test func sharedSessionRoutesBWMWithoutTerminalHistoryOrPasswordEvidence() async throws {
        let transport = try BWMMockTransport()
        let model = makeModel(transport)
        model.connect()
        #expect(model.status == .connected)
        await model.bwm.refresh()
        #expect(model.bwm.canControl)
        let config = BWMWiFiConfiguration(ssid: "test", password: "fixture-secret", port: 7777, hostname: "")
        await model.bwm.join(config)
        #expect(model.bwm.wifi.state == .connected)
        #expect(!model.output.contains("fixture-secret"))
        #expect(!model.bwm.diagnostics.contains("fixture-secret"))
        #expect(model.lastTerminalCommand.isEmpty && model.lastTerminalOutput.isEmpty)
        #expect(transport.connectCount == 1)
        #expect(transport.sentBWM == ["hw status", "hw bwm wifi --ssid \"test\" --pwd \"fixture-secret\" --port 7777"])
        model.disconnect()
        #expect(model.bwm.batteryPercent == nil)
    }

    @Test func wifiHandoffClosesOldSessionAndVerifiesSamePM5BeforeScan() async throws {
        let transport = try BWMMockTransport()
        let model = makeModel(transport)
        model.connect(); await model.bwm.refresh()
        await model.bwm.run(.wifiStatus)
        model.switchToWiFi()
        for _ in 0..<30 { await Task.yield() }
        #expect(model.status == .connected)
        #expect(model.activeEndpoint?.transport == .wifi)
        #expect(model.deviceProfile?.hardware.isProxmark5 == true)
        #expect(transport.connectCount == 2 && transport.disconnectCount > 0 && transport.waited)
        #expect(transport.executables.count == 2 && Set(transport.executables).count == 1)
        model.execute(.hfSearch)
        #expect(transport.commands.last == .hfSearch)
        #expect(!model.canUseKeys)
        model.readOnlyMode = false
        #expect(model.canUseKeys)
        #expect(!model.canWriteT5577)
        model.disconnect()
    }

    @Test func wrongPM5DuringWiFiHandoffFailsClosed() async throws {
        let transport = try BWMMockTransport()
        let model = makeModel(transport)
        model.connect(); await model.bwm.refresh(); await model.bwm.run(.wifiStatus)
        transport.version = transport.version.replacingOccurrences(of: "180A590000C064540217B40D", with: "180A590000C064540217B40E")
        model.switchToWiFi()
        for _ in 0..<30 { await Task.yield() }
        #expect(model.status == .failed)
        #expect(model.deviceProfile == nil && !model.canExecute)
        #expect(model.errorMessage?.contains("identity") == true)
    }

    @Test func firmwareUploadCannotBypassControllerAndFinalPreflightRunsAgain() async throws {
        let transport = try BWMMockTransport()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BWMFirmwareStore(root: root)
        _ = try store.save(BWMTestFixtures.image(), provenance: BWMTestFixtures.provenance(BWMTestFixtures.image()))
        let model = makeModel(transport, store: store)
        model.connect(); await model.bwm.refresh()
        do { _ = try await model.executeBWM(.upgrade(root.appending(path: BWMFirmwareImage.filename))); Issue.record("Ungated upload accepted") }
        catch { }
        await model.bwm.prepareUpdate()
        #expect(model.bwm.update.phase == .ready)
        let count = transport.sentBWM.filter { $0 == "hw status" }.count
        transport.status = transport.status.replacingOccurrences(of: "74 %", with: "12 %")
        await model.bwm.confirmUpdate()
        #expect(transport.sentBWM.filter { $0 == "hw status" }.count == count + 1)
        #expect(!transport.sentBWM.contains(where: { $0.hasPrefix("hw bwm upgrade") }))
        #expect(model.bwm.update.phase == .failure)
        model.disconnect()
    }

    @Test func simulatedOTARequiresReconnectThenVersionVerification() async throws {
        let transport = try BWMMockTransport()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BWMFirmwareStore(root: root)
        _ = try store.save(BWMTestFixtures.image(), provenance: BWMTestFixtures.provenance(BWMTestFixtures.image()))
        let model = makeModel(transport, store: store)
        model.connect(); await model.bwm.prepareUpdate(); await model.bwm.confirmUpdate()
        #expect(model.bwm.update.phase == .reconnecting)
        #expect(model.status == .disconnected)
        model.connect()
        await model.bwm.verifyUpdate()
        #expect(model.bwm.update.phase == .success)
        model.disconnect()
    }

    @Test func modifiedImageAtFinalGateSendsNoUpgrade() async throws {
        let transport = try BWMMockTransport()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BWMFirmwareStore(root: root)
        let package = try store.save(BWMTestFixtures.image(), provenance: BWMTestFixtures.provenance(BWMTestFixtures.image()))
        let model = makeModel(transport, store: store)
        model.connect(); await model.bwm.prepareUpdate()
        try Data([0]).write(to: package.imageURL)
        await model.bwm.confirmUpdate()
        #expect(model.bwm.update.phase == .failure)
        #expect(!transport.sentBWM.contains(where: { $0.hasPrefix("hw bwm upgrade") }))
        model.disconnect()
    }

    @Test func savedWirelessPreferenceDoesNotPreventUSBAutoConnection() throws {
        let name = "ProxCmdBWMTest-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("WI-FI", forKey: "pm5TransportPreference")
        let transport = try BWMMockTransport()
        let model = ConnectionModel(transport: transport, clientURL: URL(fileURLWithPath: "/usr/bin/false"),
                                    automaticallyConnect: true, transportPreferences: defaults)
        #expect(model.selectedTransport == .usb)
        #expect(model.selectedConnection == .usb)
        #expect(transport.connectCount == 1 && model.status == .connected)
        model.disconnect()
        model.selectedTransport = .ble
        #expect(defaults.string(forKey: "pm5TransportPreference") == "BLE")
    }

    @Test func cachedNetworkFromAnotherPM5CannotBeUsedForHandoff() async throws {
        let transport = try BWMMockTransport()
        let model = makeModel(transport)
        model.connect(); await model.bwm.refresh(); await model.bwm.run(.wifiStatus)
        transport.version = transport.version.replacingOccurrences(of: "180A590000C064540217B40D", with: "180A590000C064540217B40E")
        model.refreshDevice(); await model.bwm.refresh()
        model.switchToWiFi()
        #expect(model.activeEndpoint?.transport == .usb)
        #expect(transport.connectCount == 1)
        model.disconnect()
    }

    private func makeModel(_ transport: BWMMockTransport, store: BWMFirmwareStore? = nil) -> ConnectionModel {
        ConnectionModel(transport: transport, clientURL: URL(fileURLWithPath: "/usr/bin/false"),
                        automaticallyConnect: false, automaticallyDiscover: false, bwmStore: store)
    }
}

@MainActor
private final class BWMMockTransport: DeviceTransport {
    var onOutput: ((Data) -> Void)?
    var onExit: ((Int32) -> Void)?
    var onCommandCompleted: (() -> Void)?
    var onFailure: ((String) -> Void)?
    var version: String
    var status: String
    var sentBWM: [String] = []
    var commands: [DeviceCommand] = []
    var executables: [String] = []
    var connectCount = 0
    var disconnectCount = 0
    var waited = false
    init() throws {
        version = try String(contentsOf: BWMTestFixtures.root.appending(path: "pm5-hw-version-live.txt"), encoding: .utf8)
        status = try BWMTestFixtures.status()
    }
    func availableEndpoints() -> [ConnectionEndpoint] { [ConnectionEndpoint(transport: .usb, address: "/dev/cu.unit-test-only")] }
    func connect(executable: URL, endpoint: ConnectionEndpoint) throws { connectCount += 1; executables.append(executable.path) }
    func send(_ command: DeviceCommand) throws {
        commands.append(command)
        onOutput?(Data((command == .version ? version : "No known tags found\n").utf8))
        onCommandCompleted?()
    }
    func sendBWM(_ command: BWMCommand) throws {
        sentBWM.append(try command.input())
        switch command {
        case .identity: onOutput?(Data(version.utf8))
        case .status: onOutput?(Data(status.utf8))
        case .wifiStatus: onOutput?(Data("[+] BWM WiFi connected, IP 192.168.1.2\n".utf8))
        case .join:
            onOutput?(Data("echo fixture-".utf8)); onOutput?(Data("secret\n[+] BWM on WiFi at 192.168.1.2\n".utf8))
        case .upgrade: onOutput?(Data("[+] BWM firmware uploaded; resetting the PM5 to re-sync the link...\n".utf8))
        default: break
        }
        onCommandCompleted?()
    }
    func waitUntilDisconnected() async throws { waited = true }
    func disconnect() { disconnectCount += 1 }
}
