import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct USBChargingTests {
    private func model(_ transport: ChargingTransport, enabled: Bool = true,
                       timeout: Duration = .seconds(5)) -> ConnectionModel {
        ConnectionModel(transport: transport, clientURL: URL(fileURLWithPath: "/usr/bin/true"),
            initialRoute: nil, automaticallyConnect: false, automaticallyDiscover: false,
            pauseChargingOnUSB: enabled, chargingTimeout: timeout)
    }

    private func settle(_ connection: ConnectionModel) async {
        for _ in 0..<100 where connection.usbCharging.working { await Task.yield() }
    }

    @Test func actualPM5DevicePrefixAllowsChargingWithoutWirelessFirmware() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let raw = try String(contentsOf: root.appending(path: "Fixtures/BWM/hw-status-pm5-live-20261002.txt"), encoding: .utf8)
        let parsed = BWMOutputParser.status(raw)
        #expect(parsed.supportsCharging && parsed.chargingEnabled == true)
        #expect(parsed.chargePercent == 82)
        #expect(parsed.fields["Charge voltage"] == "4095 mV")
        #expect(!parsed.responsive && parsed.rawOutput == raw)
        let transport = try ChargingTransport()
        transport.status = raw
        let connection = model(transport)
        connection.connect()
        await settle(connection)
        #expect(connection.readOnlyMode && connection.bwm.status.chargingEnabled == false)
        #expect(transport.calls == ["hw version", "hw status", "hw bwm charge off", "hw status"])
        connection.usbCharging.setEnabled(false)
        await settle(connection)
        #expect(connection.bwm.status.chargingEnabled == true)
        await connection.disconnectIntentionally()
        let ambiguous = BWMOutputParser.status(raw + "\n[#] Charge enable....... disabled\n")
        #expect(!ambiguous.supportsCharging && ambiguous.chargingEnabled == nil)
    }

    @Test func unresponsiveESPDoesNotBlockChargerAndMaintenanceStopsAfterOff() async throws {
        let transport = try ChargingTransport()
        transport.status = transport.status.replacingOccurrences(of: "v1.0.0-14-g4818511", with: "unknown (link unavailable)")
        let connection = model(transport)
        connection.usbCharging.maintenanceInterval = .milliseconds(40)
        connection.connect()
        await settle(connection)
        #expect(connection.readOnlyMode)
        #expect(!connection.bwm.status.responsive)
        #expect(connection.bwm.status.chargingEnabled == false)
        #expect(throws: TerminalCommandError.self) { try connection.executeTerminal("hw bwm charge off") }
        for _ in 0..<100 where transport.calls.filter({ $0 == "hw bwm charge off" }).count < 2 {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(transport.calls.filter { $0 == "hw bwm charge off" }.count >= 2)
        connection.usbCharging.setEnabled(false)
        await settle(connection)
        #expect(connection.bwm.status.chargingEnabled == true)
        let count = transport.calls.count
        try await Task.sleep(for: .milliseconds(100))
        #expect(transport.calls.count == count)
        connection.usbCharging.setEnabled(true)
        await settle(connection)
        await connection.disconnectIntentionally()
        let disconnectedCount = transport.calls.count
        try await Task.sleep(for: .milliseconds(100))
        #expect(transport.calls.count == disconnectedCount)
    }

    @Test func preferenceDefaultsAndPersistencePreserveExistingValues() throws {
        let name = "USBCharging-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "automaticallyConnectDevices")
        defaults.set("kept", forKey: "unrelated")
        let prefs = AppPreferences(defaults: defaults)
        #expect(prefs.pauseChargingOnUSB)
        #expect(prefs.automaticallyConnectDevices)
        #expect(defaults.object(forKey: "pauseChargingOnUSB") == nil)
        prefs.pauseChargingOnUSB = false
        #expect(!AppPreferences(defaults: defaults).pauseChargingOnUSB)
        #expect(defaults.string(forKey: "unrelated") == "kept")
        #expect(defaults.bool(forKey: "automaticallyConnectDevices"))
        #expect(ConnectionPreference.allCases.map(\.rawValue) == ["Auto-connect (USB)", "Pause Charging on USB"])
        #expect(ConnectionPreference.allCases.allSatisfy { !$0.help.isEmpty })
        #expect(ConnectionPreference.autoConnect.help.contains("USB"))
        #expect(ConnectionPreference.pauseCharging.help == "Stops battery charging while a PM5 is connected to ProxCmd_ by USB. The PM5 continues running from USB power.")
    }

    @Test func usbPM5PausesOnlyAfterSupportedStatusAndHidesAutomationOutput() async throws {
        let transport = try ChargingTransport()
        let connection = model(transport)
        connection.connect()
        await settle(connection)
        #expect(connection.status == .connected && connection.canExecute)
        #expect(transport.calls == ["hw version", "hw status", "hw bwm charge off", "hw status"])
        #expect(connection.bwm.status.chargingEnabled == false)
        #expect(connection.usbCharging.restoreNeeded)
        #expect(!connection.output.contains("Charging disabled"))
        #expect(!connection.output.contains("Battery SoC"))
        connection.refreshDevice()
        await settle(connection)
        #expect(transport.calls.filter { $0 == "hw bwm charge off" }.count == 1)
        await connection.disconnectIntentionally()
        #expect(Array(transport.calls.suffix(3)) == ["hw bwm charge on", "hw status", "disconnect"])
        #expect(connection.status == .disconnected)
        #expect(connection.usbCharging.diagnostics.contains("Normal charging restored before releasing USB."))
    }

    @Test func disabledPreferenceDoesNothingAndTurningOffRestores() async throws {
        let transport = try ChargingTransport()
        let connection = model(transport, enabled: false)
        connection.connect()
        await settle(connection)
        #expect(transport.calls == ["hw version"])
        connection.usbCharging.setEnabled(true)
        await settle(connection)
        #expect(connection.bwm.status.chargingEnabled == false)
        connection.usbCharging.setEnabled(false)
        await settle(connection)
        #expect(connection.bwm.status.chargingEnabled == true)
        let before = transport.calls.count
        await connection.disconnectIntentionally()
        #expect(transport.calls.count == before + 1)
    }

    @Test func unsupportedChargerTelemetryNeverReceivesChargerCommand() async throws {
        for raw in ["[!] firmware built without BWM link support\n",
                    "[=] BWM link baud....... 460800 bps\n", "malformed"] {
            let transport = try ChargingTransport()
            transport.statusOverride = raw
            let connection = model(transport)
            connection.connect()
            await settle(connection)
            #expect(connection.status == .connected && connection.canExecute)
            #expect(transport.calls == ["hw version", "hw status"])
            #expect(connection.usbCharging.message != nil)
            #expect(connection.bwm.status.chargingEnabled == nil)
            connection.disconnect()
        }
    }

    @Test func chargerFailureKeepsReaderUsableAndNeverClaimsPaused() async throws {
        let transport = try ChargingTransport()
        transport.failCharge = true
        let connection = model(transport)
        connection.connect()
        await settle(connection)
        #expect(connection.status == .connected && connection.canExecute)
        #expect(connection.bwm.status.chargingEnabled == nil)
        #expect(connection.usbCharging.message != nil)
        #expect(transport.calls.filter { $0 == "hw bwm charge off" }.count == 1)
        await connection.disconnectIntentionally()
        #expect(connection.status == .disconnected)
        #expect(connection.errorMessage?.contains("restore") == true)
    }

    @Test func pauseAcknowledgementWithoutDisabledTelemetryIsNotSuccess() async throws {
        let transport = try ChargingTransport()
        transport.ignoreCharge = true
        let connection = model(transport)
        connection.connect()
        await settle(connection)
        #expect(connection.bwm.status.chargingEnabled == nil)
        #expect(connection.usbCharging.message != nil)
        await connection.disconnectIntentionally()
    }

    @Test func missingUSBDoesNotAttemptRestoreAndRetainsDiagnostic() async throws {
        let transport = try ChargingTransport()
        let connection = model(transport)
        connection.connect()
        await settle(connection)
        transport.present = false
        connection.refreshEndpoints()
        #expect(connection.status == .disconnected)
        #expect(!transport.calls.contains("hw bwm charge on"))
        #expect(connection.usbCharging.diagnostics.last?.contains("restore was not confirmed") == true)
    }

    @Test func timedOutRestoreIsBoundedAndDisconnectCompletes() async throws {
        let transport = try ChargingTransport()
        let connection = model(transport, timeout: .milliseconds(20))
        connection.connect()
        await settle(connection)
        transport.hangChargeOn = true
        await connection.disconnectIntentionally()
        #expect(connection.status == .disconnected)
        #expect(!connection.intentionalDisconnecting)
        #expect(connection.errorMessage?.contains("restore") == true)
        #expect(transport.calls.last == "disconnect")
        #expect(transport.calls.filter { $0 == "hw bwm charge on" }.count == 1)
    }

    @Test func timedOutPauseKeepsConnectionAndDrainsLateResponseSafely() async throws {
        let transport = try ChargingTransport()
        transport.hangChargeOff = true
        let connection = model(transport, timeout: .milliseconds(1))
        connection.connect()
        for _ in 0..<1000 where connection.usbCharging.message == nil {
            try await Task.sleep(for: .milliseconds(1))
        }
        #expect(connection.status == .connected)
        #expect(connection.usbCharging.message != nil)
        #expect(connection.bwm.status.chargingEnabled == nil)
        #expect(!transport.calls.contains("disconnect"))
        transport.complete("[!] command timeout\n")
        #expect(connection.canExecute)
        await connection.disconnectIntentionally()
    }

    @Test func nonPM5ReadersAndWirelessNeverRequestCharging() async throws {
        for (name, route) in [("pm3-512-v4.23346-source-derived", PhysicalDeviceFamily.proxmark3),
                              ("icopy-x-flash-hw-version-unified-live", .iCopyX)] {
            let transport = try ChargingTransport(versionName: name)
            let connection = model(transport)
            connection.connect()
            await settle(connection)
            #expect(connection.operationProfile?.family == route)
            #expect(transport.calls == ["hw version"])
            connection.disconnect()
        }
        let transport = try ChargingTransport()
        for kind in [ConnectionTransport.ble, .wifi, .simulated] {
            let endpoint = ConnectionEndpoint(transport: kind, address: "fixture")
            let profile = try #require(DeviceProfileParser.parse(transport.version, endpoint: endpoint, expectedFamily: .proxmark5))
            #expect(!USBChargingController.eligible(profile: profile, endpoint: endpoint))
        }
        #expect(!USBChargingController.eligible(profile: nil, endpoint: transport.endpoint))
        let easy = DeviceHardwareIdentity(family: .proxmark, model: "Proxmark3 Easy", variant: "512 KB",
            microcontroller: "AT91SAM7S512", fpga: nil, flash: "512 KB", externalFlash: nil)
        let base = try #require(DeviceProfileParser.parse(transport.version, endpoint: transport.endpoint))
        let profile = DeviceProfile(hardware: easy, firmware: base.firmware, connection: base.connection, capabilities: [])
        #expect(!USBChargingController.eligible(profile: profile, endpoint: transport.endpoint))
    }

    @Test func intentionalPortSwitchRestoresOldUSBSessionBeforeOpeningNewOne() async throws {
        let transport = try ChargingTransport()
        transport.extraPort = true
        let connection = model(transport)
        connection.connect()
        await settle(connection)
        connection.selectedAddress = transport.second.address
        connection.switchEndpoint()
        for _ in 0..<100 { await Task.yield() }
        await settle(connection)
        let restored = try #require(transport.calls.firstIndex(of: "hw bwm charge on"))
        let closed = try #require(transport.calls.firstIndex(of: "disconnect"))
        #expect(restored < closed)
        #expect(connection.activeEndpoint == transport.second)
        await connection.disconnectIntentionally()
    }

    @Test func wifiHandoffRestoresWhileStillOnUSBAndDoesNotPauseOverWiFi() async throws {
        let transport = try ChargingTransport()
        let connection = model(transport)
        connection.connect()
        await settle(connection)
        await connection.bwm.run(.wifiStatus)
        connection.switchToWiFi()
        for _ in 0..<100 { await Task.yield() }
        #expect(connection.activeEndpoint?.transport == .wifi)
        let restore = try #require(transport.calls.firstIndex(of: "hw bwm charge on"))
        let close = try #require(transport.calls.firstIndex(of: "disconnect"))
        #expect(restore < close)
        #expect(transport.chargerTransports == [.usb, .usb])
        #expect(!connection.usbCharging.restoreNeeded)
        connection.disconnect()
    }

    @Test func normalDisconnectBeforeBLESelectionRestoresOnlyThroughUSB() async throws {
        let transport = try ChargingTransport()
        let connection = model(transport)
        connection.connect()
        await settle(connection)
        await connection.disconnectIntentionally()
        connection.selectedTransport = .ble
        #expect(transport.chargerTransports == [.usb, .usb])
        #expect(transport.calls.last == "disconnect")
    }

    @Test func firmwareVerificationOwnsSessionUntilChargingHandoff() async throws {
        let transport = try ChargingTransport()
        let connection = model(transport, enabled: false)
        connection.connect()
        #expect(connection.reserveForFirmware() != nil)
        connection.usbCharging.setEnabled(true)
        try await connection.connectForFirmwareVerification(executable: URL(fileURLWithPath: "/usr/bin/true"), endpoint: transport.endpoint)
        await Task.yield()
        #expect(connection.status == .connected && connection.firmwareOperationActive)
        #expect(!transport.calls.contains("hw bwm charge off"))
        connection.refreshEndpoints()
        #expect(transport.calls.filter { $0 == "hw version" }.count == 2)
        connection.releaseFirmwareReservation()
        await settle(connection)
        #expect(connection.readOnlyMode && connection.bwm.status.chargingEnabled == false)
        #expect(transport.calls.suffix(3) == ["hw status", "hw bwm charge off", "hw status"])
        await connection.disconnectIntentionally()
    }

    @Test func chargingCommandsNeverTouchAutoOffOrPowerPath() throws {
        #expect(try BWMCommand.charging(false).input() == "hw bwm charge off")
        #expect(try BWMCommand.charging(true).input() == "hw bwm charge on")
        #expect(!USBChargingController.acknowledged("failed: Charging disabled", enabled: false))
        #expect(!USBChargingController.acknowledged("Charging enabled. Verify with hw status.", enabled: false))
        #expect(BWMOutputParser.status("Charge enable....... disabled\nCharge enable....... enabled").chargingEnabled == nil)
    }
}

private final class ChargingFixtureBundle {}

@MainActor
private final class ChargingTransport: DeviceTransport {
    var onOutput: ((Data) -> Void)?
    var onExit: ((Int32) -> Void)?
    var onCommandCompleted: (() -> Void)?
    var onFailure: ((String) -> Void)?
    let endpoint = ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem-charging-fixture")
    let second = ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem-charging-fixture-2")
    var version: String
    var status: String
    var present = true
    var extraPort = false
    var statusOverride: String?
    var failCharge = false
    var ignoreCharge = false
    var hangChargeOn = false
    var hangChargeOff = false
    var calls: [String] = []
    var activeTransport = ConnectionTransport.usb
    var chargerTransports: [ConnectionTransport] = []

    static func fixture(_ name: String) throws -> String {
        let url = try #require(Bundle(for: ChargingFixtureBundle.self).url(forResource: name, withExtension: "txt"))
        return try String(contentsOf: url, encoding: .utf8)
    }
    init(versionName: String = "pm5-hw-version-live") throws {
        version = try Self.fixture(versionName)
        status = try String(contentsOf: BWMTestFixtures.root.appending(path: "hw-status-source.txt"), encoding: .utf8)
    }
    func availableEndpoints() -> [ConnectionEndpoint] { present ? extraPort ? [endpoint, second] : [endpoint] : [] }
    func connect(executable: URL, endpoint: ConnectionEndpoint) throws { activeTransport = endpoint.transport }
    func disconnect() { calls.append("disconnect") }
    func send(_ command: DeviceCommand) throws { calls.append(command.pm5Command); complete(version) }
    func sendBWM(_ command: BWMCommand) throws {
        calls.append(try command.input())
        switch command {
        case .status: complete(statusOverride ?? status)
        case .wifiStatus: complete("[+] BWM WiFi connected, IP 192.168.1.2\n")
        case .charging(let enabled):
            chargerTransports.append(activeTransport)
            if enabled && hangChargeOn || !enabled && hangChargeOff { return }
            if failCharge { complete("[!] charger did not respond (check BWM present)\n"); return }
            if !ignoreCharge {
                status = status.replacingOccurrences(of: "Charge enable....... " + (enabled ? "disabled" : "enabled"),
                    with: "Charge enable....... " + (enabled ? "enabled" : "disabled"))
            }
            complete("[+] Charging " + (enabled ? "enabled" : "disabled") + ". Verify with hw status.\n")
        default: Issue.record("Unexpected BWM command")
        }
    }
    func complete(_ raw: String) { onOutput?(Data(raw.utf8)); onCommandCompleted?() }
}
