import Foundation
import Testing
@testable import ProxCommand

struct BWMNextPresentationTests {
    @Test func terminalCompletionViewportAndControlsMatchRequestedPresentation() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let terminal = try String(contentsOf: root.appending(path: "ProxCommand/UI/TerminalView.swift"), encoding: .utf8)
        #expect(terminal.contains("onChange(of: connection.terminalCompletionCount)"))
        #expect(terminal.contains("anchor: .bottomLeading"))
        #expect(!terminal.contains("onChange(of: connection.output.count)"))
        #expect(!terminal.contains("Button(\"Ctrl-C\")"))
        #expect(!terminal.contains("text.badge.star"))
        #expect(terminal.contains("Button(\"History\")") && terminal.contains("Menu(\"Actions\")"))
        #expect(terminal.contains("Auto-copy command + output") && terminal.contains(".toggleStyle(.checkbox)"))
        #expect(terminal.contains("connection.interruptTerminal()"))
        let device = try String(contentsOf: root.appending(path: "ProxCommand/UI/BWMView.swift"), encoding: .utf8)
        #expect(!device.contains("GitHub token") && !device.contains("Battery Setup") && !device.contains("Set Capacity"))
        #expect(device.contains("Configure Wi-Fi") && device.contains("BWM Bluetooth Settings"))
        #expect(device.contains("Prepare Latest BWM Firmware") && device.contains("Download Build Tools"))
        #expect(!device.contains("Charging control is unavailable"))
    }
}
