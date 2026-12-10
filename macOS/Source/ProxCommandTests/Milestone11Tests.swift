import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct Milestone11Tests {
    @Test func firmwareOverviewSeparatesDownloadAndInstall() {
        let release = FirmwareCatalog.local.latestSupported.release
        let available = FirmwareOverview(installedRaw: "v4.21611-1714-gf76ae2b3f-suspect", supported: release, downloaded: false)
        let downloaded = FirmwareOverview(installedRaw: "v4.21611-1714-gf76ae2b3f-suspect", supported: release, downloaded: true)
        #expect(available.primaryAction == .download)
        #expect(downloaded.primaryAction == .install)
        #expect(available.installed == "v4.21611 (Development Build)")
        #expect(downloaded.latestSupported == "v4.23346 (Frosty Lemon)")
        #expect(available.updateAvailable)
        #expect(downloaded.updateAvailable)
        #expect(available.status == "Update available")
        #expect(downloaded.status == "Downloaded · ready to install")
        #expect(FirmwareOverview(installedRaw: nil, supported: release, downloaded: false).status == "Connect a Proxmark5")
    }

    @Test func standardFirmwarePlanHasNoHiddenComponents() {
        let presentation = FirmwareInstallPresentation.standard(target: FirmwareCatalog.local.latestSupported)
        #expect(presentation.components.count == 1)
        #expect(presentation.components[0] == FirmwareComponentChoice(kind: .fullimage, isIncluded: true, updateVersion: "v4.23346 (Frosty Lemon)"))
        #expect(presentation.components.filter(\.isIncluded).map(\.kind) == [.fullimage])
    }

    @Test func terminalHistoryNavigatesAndRestoresDraft() {
        let history = TerminalHistory()
        history.record("hw version")
        history.record("hf search")
        #expect(history.previous(current: "hw") == "hf search")
        #expect(history.previous(current: "hf search") == "hw version")
        #expect(history.next() == "hf search")
        #expect(history.next() == "hw")
    }

    @Test func terminalUsesExistingTransportAndRejectsUnapprovedInput() throws {
        let transport = TerminalFixtureTransport()
        let connection = ConnectionModel(transport: transport, clientURL: URL(fileURLWithPath: "/usr/bin/true"), automaticallyConnect: false)
        #expect(connection.readOnlyMode)
        connection.connect()
        transport.onOutput?(Data(TerminalFixtureTransport.version.utf8))
        transport.onCommandCompleted?()
        #expect(connection.status == .connected)
        #expect(throws: TerminalCommandError.unsafe) { try connection.executeTerminal("hf unapproved operation") }
        #expect(throws: TerminalCommandError.unsafe) { try connection.executeTerminal("hw version; hf search") }
        #expect(transport.terminalCommands.isEmpty)
        try connection.executeTerminal("hw version")
        #expect(transport.terminalCommands == ["hw version"])
        #expect(transport.connectCount == 1)
        #expect(!connection.canExecute)
        transport.onCommandCompleted?()
        #expect(connection.canExecute)
        #expect(transport.connectCount == 1)
        connection.readOnlyMode = false
        try connection.executeTerminal("hf unapproved operation")
        #expect(transport.terminalCommands.last == "hf unapproved operation")
    }

    @Test func terminalCompletionProducesOneTranscriptForSuccessErrorAndCancel() throws {
        let transport = TerminalFixtureTransport()
        let connection = ConnectionModel(transport: transport, clientURL: URL(fileURLWithPath: "/usr/bin/true"), automaticallyConnect: false)
        connection.connect()
        transport.onOutput?(Data(TerminalFixtureTransport.version.utf8)); transport.onCommandCompleted?()
        var transcripts: [String] = []
        connection.onTerminalCommandCompleted = { transcripts.append(TerminalTranscript.format(command: $0, output: $1)) }
        try connection.executeTerminal("hw status")
        let wide = String(repeating: "column ", count: 100) + "\nlast line\n"
        transport.onOutput?(Data(wide.utf8))
        #expect(transcripts.isEmpty && connection.terminalCompletionCount == 0)
        transport.onCommandCompleted?()
        #expect(transcripts == ["hw status\n" + wide])
        #expect(connection.lastTerminalTranscript == transcripts.last)
        try connection.executeTerminal("hw status")
        #expect(connection.interruptTerminal())
        #expect(transcripts.count == 1)
        transport.onOutput?(Data("cancelled\n".utf8)); transport.onCommandCompleted?()
        #expect(transcripts.last == "hw status\ncancelled\n")
        try connection.executeTerminal("hw status")
        transport.onOutput?(Data("partial".utf8)); transport.onFailure?("Client error")
        #expect(transcripts.last == "hw status\npartial\nClient error\n")
        #expect(connection.terminalCompletionCount == 3)
        transport.onCommandCompleted?()
        #expect(transcripts.count == 3)
    }

    @Test func terminalAutoCopyPreferenceDefaultsOffAndPersists() throws {
        let name = "TerminalAutoCopy-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = AppPreferences(defaults: defaults)
        #expect(!preferences.autoCopyTerminalOutput)
        preferences.autoCopyTerminalOutput = true
        #expect(AppPreferences(defaults: defaults).autoCopyTerminalOutput)
    }

    @Test func terminalKeepsLongReadActiveUntilCompletionOrExplicitInterrupt() throws {
        let transport = TerminalFixtureTransport()
        let connection = ConnectionModel(transport: transport, clientURL: URL(fileURLWithPath: "/usr/bin/true"),
                                         automaticallyConnect: false)
        connection.connect()
        transport.onOutput?(Data(TerminalFixtureTransport.version.utf8))
        transport.onCommandCompleted?()
        #expect(connection.status == .connected)

        try connection.executeTerminal("hf iclass dump --ns")
        #expect(transport.terminalCommands == ["hf iclass dump --ns"])
        transport.onOutput?(Data("[+] Default to AA1 (debit)\n".utf8))
        transport.onOutput?(Data("[+] Card has at least 2 application areas\n".utf8))
        #expect(connection.terminalCommandActive)
        #expect(!connection.canUseTerminal)
        #expect(connection.lastTerminalOutput.contains("Card has at least 2 application areas"))
        transport.onOutput?(Data("[+] Dump completed\n".utf8))
        transport.onCommandCompleted?()
        #expect(!connection.terminalCommandActive)
        #expect(connection.canUseTerminal)

        try connection.executeTerminal("hf iclass dump --ns")
        #expect(connection.interruptTerminal())
        #expect(transport.interruptCount == 1)
        #expect(connection.terminalCommandActive)
        transport.onOutput?(Data("[!] aborted via keyboard!\n".utf8))
        transport.onCommandCompleted?()
        #expect(!connection.terminalCommandActive)
        #expect(connection.status == .connected)
    }

    @Test func savedPromptPersistsAndHistoryRemainsIndependent() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "Terminal-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let snippetsFile = root.appending(path: "terminal-snippets.json")
        let historyFile = root.appending(path: "terminal-history.json")
        let snippets = TerminalSnippetStore(fileURL: snippetsFile)
        let history = TerminalHistory(fileURL: historyFile)
        history.setPersistence(true)
        let metadata = try IcemanCommandMetadata(data: Data("""
        {"commands":{"hw version":{"command":"hw version","description":"Show device version"}}}
        """.utf8))
        try snippets.add(command: "hw version", metadata: metadata)
        let saved = try #require(snippets.snippets.first)
        #expect(saved.name == "hw version")
        #expect(saved.command == "hw version")
        #expect(history.commands.isEmpty)
        let reopened = try #require(TerminalSnippetStore(fileURL: snippetsFile).snippets.first)
        #expect(reopened == saved)
        #expect(reopened.command == "hw version")
        #expect(TerminalHistory(fileURL: historyFile).commands.isEmpty)
        history.record("hw version")
        let restoredHistory = TerminalHistory(fileURL: historyFile)
        restoredHistory.setPersistence(true)
        #expect(restoredHistory.commands == ["hw version"])
    }

    @Test func deviceHistoryPersistsIdentityAcrossEndpointAndRename() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "devices.json")
        let endpoint = ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem2101")
        let first = try #require(DeviceProfileParser.parse(TerminalFixtureTransport.version, endpoint: endpoint))
        let history = DeviceHistory(file: file)
        history.record(.connected, profile: first)
        history.record(.hfScan, profile: first)
        let id = try #require(history.device(for: first)?.id)
        history.rename(id: id, to: "Desk PM5")
        let alias = try #require(DeviceProfileParser.parse(TerminalFixtureTransport.version, endpoint: ConnectionEndpoint(transport: .usb, address: "/dev/tty.usbmodem2101")))
        history.record(.connected, profile: alias)
        #expect(history.devices.count == 1)
        #expect(history.device(for: alias)?.displayName == "Desk PM5")
        #expect(history.device(for: alias)?.scanCount == 1)
        let reopened = DeviceHistory(file: file)
        #expect(reopened.device(for: alias)?.id == id)
        #expect(reopened.activities.count == 3)
        #expect(reopened.dashboard(for: nil).scans == 1)
        #expect(reopened.dashboard(for: id).hfScans == 1)
        let secondOutput = TerminalFixtureTransport.version.replacingOccurrences(of: "0x180A590000C064540217B40D", with: "0x180A590000C064540217B40E")
        let second = try #require(DeviceProfileParser.parse(secondOutput, endpoint: endpoint))
        reopened.record(.connected, profile: second)
        #expect(reopened.device(for: second)?.displayName == "Proxmark5 (2)")
        #expect(reopened.dashboard(for: id).recentActivity.count == 3)
        #expect(reopened.dashboard(for: second.hardware.uniqueIdentifier).recentActivity.count == 1)
    }
}

@MainActor
private final class TerminalFixtureTransport: DeviceTransport {
    var onOutput: ((Data) -> Void)?
    var onExit: ((Int32) -> Void)?
    var onCommandCompleted: (() -> Void)?
    var onFailure: ((String) -> Void)?
    var connectCount = 0
    var terminalCommands: [String] = []
    var interruptCount = 0

    static let version = """
     [ Proxmark5 ]
     [ Model ]
      Firmware.................. PM5
     [ ARM ]
      OS......... Iceman/master/v4.21611-1714-gf76ae2b3f-suspect 2026-09-16 08:46:11 0cf15dcf2
     [ Hardware ]
      --= uC: AT32F437
      --= Processor Unique ID: 0x180A590000C064540217B40D
    """ + "\n"

    func availableEndpoints() -> [ConnectionEndpoint] {
        [ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem2101")]
    }
    func connect(executable: URL, endpoint: ConnectionEndpoint) throws { connectCount += 1 }
    func send(_ command: DeviceCommand) throws { }
    func sendTerminal(_ command: String) throws { terminalCommands.append(command) }
    func interruptTerminal() -> Bool { interruptCount += 1; return true }
    func disconnect() { }
}
