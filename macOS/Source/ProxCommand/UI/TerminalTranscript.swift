import AppKit

nonisolated enum TerminalTranscript {
    static func format(command: String, output: String) -> String { command + "\n" + output }

    @MainActor static func copy(command: String, output: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(format(command: command, output: output), forType: .string)
    }
}
