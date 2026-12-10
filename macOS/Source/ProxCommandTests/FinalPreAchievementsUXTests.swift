import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct FinalPreAchievementsUXTests {
    private func defaults() -> (String, UserDefaults) {
        let suite = "FinalUX." + UUID().uuidString
        return (suite, UserDefaults(suiteName: suite)!)
    }

    @Test func freshSidebarAndStartupDefaults() {
        let (suite, defaults) = defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        #expect(preferences.visibleSections == [.home, .scan, .cards, .compare, .write, .emulate, .device, .terminal])
        #expect(!preferences.sidebarOrder.contains(.analyze))
        #expect(!preferences.restoreTerminalOutput)
        #expect(!preferences.startFromLastTab)
        preferences.lastOpenedTab = "terminal"
        #expect(preferences.startupDestination(readOnly: true) == .home)
        preferences.startFromLastTab = true
        #expect(preferences.startupDestination(readOnly: true) == .home)
        for section in ["keys", "write", "securityTools", "achievements", "analyze", "removed"] {
            preferences.lastOpenedTab = section
            #expect(preferences.startupDestination(readOnly: true) == .home)
        }
        preferences.setVisible(true, for: .securityTools)
        preferences.lastOpenedTab = "securityTools"
        #expect(preferences.startupDestination(readOnly: false) == .securityTools)
        #expect(preferences.startupDestination(readOnly: true) == .home)
    }

    @Test func existingSidebarAndIndependentTerminalPreferencesPersist() throws {
        let (suite, defaults) = defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let saved = try JSONSerialization.data(withJSONObject: ["order": ["home", "keys", "sessions", "terminal", "analyze"], "hidden": ["scan"]])
        defaults.set(saved, forKey: "sidebarPreferences")
        let preferences = AppPreferences(defaults: defaults)
        #expect(preferences.sidebarOrder.prefix(4) == [.home, .keys, .securityTools, .sessions])
        #expect(preferences.visibleSections.contains(.keys))
        #expect(!preferences.visibleSections.contains(.scan))
        #expect(!preferences.sidebarOrder.contains(.analyze))
        #expect(defaults.data(forKey: "sidebarPreferences") == saved)
        preferences.saveTerminalHistory = true
        preferences.restoreTerminalOutput = true
        preferences.retainTerminalOutput("hw version\ncompleted output\n")
        let reopened = AppPreferences(defaults: defaults)
        #expect(reopened.saveTerminalHistory && reopened.restoreTerminalOutput)
        #expect(reopened.completedTerminalOutput == "hw version\ncompleted output\n")
    }

    @Test(arguments: [DeviceCommand.hfSearch, .lfSearch]) func stopRestartsReaderWithoutDroppingDeviceContext(command: DeviceCommand) async throws {
        let transport = FinalUXTransport()
        let connection = connected(transport)
        let original = connection.deviceProfile
        connection.execute(command)
        #expect(connection.cancelOperation())
        #expect(connection.scanStatus == "Stopping…")
        #expect(!connection.cancelOperation())
        #expect(connection.operationReconnecting && !connection.canExecute)
        #expect(connection.deviceProfile == original && connection.activeEndpoint != nil)
        #expect(transport.disconnects == 1)
        for _ in 0..<100 where connection.activeCommand != .version { await Task.yield() }
        #expect(connection.scanStatus == "Reconnecting…")
        #expect(connection.deviceProfile == original)
        transport.onOutput?(Data(FinalUXTransport.identity.utf8))
        transport.onCommandCompleted?()
        #expect(connection.status == .connected && connection.canExecute)
        #expect(!connection.operationReconnecting && connection.scanStatus == "Stopped")
        connection.execute(.lfSearch)
        transport.onOutput?(Data("No known tags found\n".utf8))
        transport.onCommandCompleted?()
        #expect(connection.canExecute && transport.disconnects == 1)
        try connection.executeTerminal("hw version")
        transport.onOutput?(Data("terminal reply\n".utf8))
        transport.onCommandCompleted?()
        #expect(connection.terminalPaneOutput == "terminal reply\n")
        connection.disconnect()
        #expect(connection.status == .disconnected && transport.disconnects == 2)
    }

    @Test func explicitHomeDisconnectCancelsPendingRestart() async {
        let transport = FinalUXTransport()
        let connection = connected(transport)
        connection.execute(.hfSearch)
        #expect(connection.cancelOperation())
        connection.disconnect()
        for _ in 0..<20 { await Task.yield() }
        #expect(!connection.operationReconnecting && connection.status == .disconnected)
        #expect(connection.deviceProfile == nil && connection.activeCommand == nil)
    }

    @Test func wrongReaderDuringRestartFailsClosed() async {
        let transport = FinalUXTransport()
        let connection = connected(transport)
        connection.execute(.lfSearch)
        #expect(connection.cancelOperation())
        for _ in 0..<100 where connection.activeCommand != .version { await Task.yield() }
        transport.onOutput?(Data("not a supported reader\n".utf8))
        transport.onCommandCompleted?()
        #expect(connection.status == .failed && !connection.canExecute)
    }

    @Test func readStopRetainsScanAndReconnects() async {
        let transport = FinalUXTransport()
        let connection = connected(transport)
        connection.execute(.hfSearch)
        transport.onOutput?(Data("[+] iCLASS / Picopass CSN: 70 CF 52 1A FE FF 12 E0\n[+] Valid iCLASS tag / PicoPass tag found\n".utf8))
        transport.onCommandCompleted?()
        let scan = connection.scanResult
        connection.readCard()
        #expect(connection.activeCommand == .iclassInfo)
        #expect(connection.canStopReadOperation && connection.cancelOperation())
        #expect(connection.deviceProfile != nil && connection.scanResult?.rawOutput == scan?.rawOutput)
        for _ in 0..<100 where connection.activeCommand != .version { await Task.yield() }
        transport.onOutput?(Data(FinalUXTransport.identity.utf8))
        transport.onCommandCompleted?()
        #expect(connection.status == .connected && connection.canExecute)
    }

    @Test func retirementFailureFailsClosedRatherThanReopeningBusyClient() async {
        let transport = FinalUXTransport()
        let connection = connected(transport)
        transport.retirementFails = true
        connection.execute(.hfSearch)
        #expect(connection.cancelOperation())
        for _ in 0..<100 where connection.operationReconnecting { await Task.yield() }
        #expect(connection.status == .failed && !connection.canExecute)
        #expect(connection.errorMessage?.contains("Could not reconnect") == true)
    }

    @Test func terminalRestorationNeverSendsOrRestoresRunningState() throws {
        let transport = FinalUXTransport()
        let connection = connected(transport)
        #expect(connection.terminalPaneOutput.isEmpty)
        connection.restoreTerminalOutput("previous completed output\n")
        #expect(connection.displayedTerminalOutput(showTimestamps: false) == "previous completed output\n")
        #expect(transport.terminalCommands.isEmpty && !connection.terminalCommandActive)
        connection.restoreTerminalOutput(nil)
        #expect(connection.terminalPaneOutput.isEmpty)
        try connection.executeTerminal("hw version")
        transport.onOutput?(Data("new output\n".utf8))
        transport.onCommandCompleted?()
        #expect(connection.displayedTerminalOutput(showTimestamps: false) == "new output\n")
        #expect(connection.displayedTerminalOutput(showTimestamps: true).contains("new output"))
    }

    @Test func terminalHistoryRemainsIndependentOfOutputRestoration() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "history.json")
        let first = TerminalHistory(fileURL: file)
        first.setPersistence(true)
        first.record("hw version")
        let reopened = TerminalHistory(fileURL: file)
        reopened.setPersistence(true)
        #expect(reopened.commands == ["hw version"])
        let transport = FinalUXTransport()
        let model = connected(transport)
        #expect(model.terminalPaneOutput.isEmpty)
        #expect(transport.terminalCommands.isEmpty)
    }

    @Test func quickReadAndDetailsPresentation() throws {
        #expect(QuickReadSession.helpText.contains("temporary record"))
        #expect(QuickReadSession.helpText.contains("not saved automatically"))
        #expect(QuickReadSession.helpText.contains("compatible payload"))
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let scan = try String(contentsOf: root.appending(path: "ProxCommand/UI/ScanView.swift"), encoding: .utf8)
        #expect(scan.contains("Stop Scan") && !scan.contains("connection.disconnect()"))
        #expect(!scan.contains("\"Ready\""))
        for name in ["DeviceView", "PM5StatusView"] {
            let source = try String(contentsOf: root.appending(path: "ProxCommand/UI/\(name).swift"), encoding: .utf8)
            #expect(!source.contains("CopyableValue"))
        }
        let firmware = try String(contentsOf: root.appending(path: "ProxCommand/UI/FirmwareView.swift"), encoding: .utf8)
        #expect(!firmware.contains("Current reader client"))
        #expect(!firmware.contains("FirmwareIdentityPresentation(raw: raw).revision"))
        #expect(firmware.contains("connection.firmwareCapabilitiesVersion"))
    }

    private func connected(_ transport: FinalUXTransport) -> ConnectionModel {
        let model = ConnectionModel(transport: transport, clientURL: URL(fileURLWithPath: "/usr/bin/false"))
        transport.onOutput?(Data(FinalUXTransport.identity.utf8))
        transport.onCommandCompleted?()
        return model
    }
}

@MainActor
private final class FinalUXTransport: DeviceTransport {
    var onOutput: ((Data) -> Void)?
    var onExit: ((Int32) -> Void)?
    var onCommandCompleted: (() -> Void)?
    var onFailure: ((String) -> Void)?
    var disconnects = 0
    var interrupts = 0
    var canInterrupt = true
    var retirementFails = false
    var terminalCommands: [String] = []
    static let identity = """
     [ Proxmark5 ]
      Firmware.................. PM5
      External flash............ present
      OS......... Iceman/HEAD/v4.23346-93-g256f30f0f-suspect 2026-10-01 22:27:18 615c10b21
      --= uC: AT32F437
      --= Nonvolatile Program Memory Size: 1024 KB, Used: 371898 bytes (35%)

    """
    func availableEndpoints() -> [ConnectionEndpoint] { [.init(transport: .usb, address: "/dev/cu.fixture-finalux")] }
    func connect(executable: URL, endpoint: ConnectionEndpoint) throws { }
    func send(_ command: DeviceCommand) throws { }
    func sendTerminal(_ command: String) throws { terminalCommands.append(command) }
    func interruptOperation() -> Bool { if canInterrupt { interrupts += 1 }; return canInterrupt }
    func waitUntilDisconnected() async throws { if retirementFails { throw CocoaError(.fileReadUnknown) } }
    func disconnect() { disconnects += 1 }
}
