import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct FinalMacCorrectionTests {
    @Test func hiddenSidebarUsesHoverWithoutExtraPreference() throws {
        let suite = "community-sidebar-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "autoHideSidebar")
        defaults.set(SidebarPresentation.hidden.rawValue, forKey: "sidebarPresentation")
        let preferences = AppPreferences(defaults: defaults)
        #expect(preferences.sidebarPresentation == .hidden)
        #expect(defaults.object(forKey: "autoHideSidebar") == nil)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let content = try String(contentsOf: root.appending(path: "ProxCommand/UI/ContentView.swift"), encoding: .utf8)
        let settings = try String(contentsOf: root.appending(path: "ProxCommand/UI/SettingsView.swift"), encoding: .utf8)
        #expect(content.contains("sidebarPresentation == .hidden"))
        #expect(content.contains(".onHover { hovering in"))
        #expect(!settings.contains("Auto-hide Sidebar"))
        preferences.sidebarPresentation = .slim
        #expect(defaults.string(forKey: "sidebarPresentation") == SidebarPresentation.slim.rawValue)
    }

    @Test func firmwareContainersAndGuidedEntryStayVisible() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        func ui(_ name: String) throws -> String {
            try String(contentsOf: root.appending(path: "ProxCommand/UI/" + name + ".swift"), encoding: .utf8)
        }
        let main = try ui("FirmwareView")
        let source = try ui("PM5FirmwareSourcePicker")
        let guide = try ui("FirmwareGuideView")
        let bwm = try ui("BWMView")
        #expect(main.contains("clientPanel\n") && !main.contains("if selectedTarget != nil {\n                    clientPanel"))
        #expect(main.contains("MAIN FIRMWARE") && main.contains("CLIENT"))
        #expect(main.contains("FIRST-TIME / RECOVERY SETUP"))
        #expect(main.contains("First-Time Setup Instructions") && main.contains("Official RRG Instructions"))
        for heading in ["CLIENT", "BOOTROM"] {
            #expect(main.contains("Text(\"" + heading + "\")"))
        }
        #expect(!main.contains("Text(\"FPGA\")"))
        #expect(main.contains("Connect a PM5 to check Bootrom."))
        #expect(main.contains("Bootrom recovery instructions are available"))
        #expect(main.contains("value(\"Active\", connection.clientIdentityDisplay)"))
        #expect(!main.contains("MAC CLIENT") && !main.contains("Update unavailable in ProxCmd_"))
        #expect(main.contains("}.firmwarePanel()") && bwm.contains(".firmwarePanel()"))
        #expect(!source.contains("Technical Details") && !main.contains("Technical Details") && !guide.contains("Technical Details"))
        #expect(!bwm.contains("Technical Details") && bwm.contains("Show Raw Output"))
        #expect(main.contains("Button(\"Update…\")") && main.contains("Button(\"Continue Update…\")"))
        #expect(!main.contains("Button(\"Flash…\")") && !main.contains("View Update Progress"))
        #expect(guide.contains("Flash Main Firmware…") && guide.contains("Retry Verification"))
        #expect(!source.contains("Build Configuration") && !source.contains("Matching Client"))
        #expect(!bwm.contains("Working…") && !bwm.contains("Ready: "))
        #expect(bwm.contains("controller.chargerVerified") && bwm.contains("controller.update.uploadAcknowledged"))
    }

    @Test func firmwareFailureKeepsUsefulReasonWithoutInternalTrace() throws {
        let reason = FirmwareWorkflowPresentation.conciseReason("Managed build failed: Built client identity does not match the selected source.\nExpected source: secret internal path\nStack trace")
        #expect(reason == "Built client identity does not match the selected source.")
        #expect(!FirmwareWorkflowPresentation.conciseReason("synthetic internal error\ntrace").contains("synthetic"))
    }

    @Test func sourceProvenUploadProgressUsesAcknowledgedBytesAndResetsForRetry() throws {
        var state = BWMUpdateState()
        state.prepare(uid: "pm5", hash: "image")
        try state.begin(uid: "pm5", hash: "image")
        state.observe("Battery 74 %")
        state.observe("[=] #### [ 500 mV / 0 V / 1 Vmax ]")
        #expect(state.progress == nil)
        state.observe("[=] Uploading 12345 bytes of ESP firmware over the BWM link...")
        state.observe("[=] #### [ 9000 mV / 9 V / 12 Vmax ]")
        #expect(state.uploadSize == 12345 && state.uploadBytes == 9000 && state.progress == 72)
        state.observe("[=] #### [ 13000 mV / 13 V / 12 Vmax ]")
        #expect(state.progress == 72)
        state.observe("[=] restarting OTA from the beginning (attempt 2/6)")
        #expect(state.progress == nil)
        state.observe("[=] Uploading 12345 bytes of ESP firmware over the BWM link...")
        state.observe("[=] #### [ 12345 mV / 12 V / 12 Vmax ]")
        #expect(state.progress == 100 && state.phase == .uploading && !state.uploadAcknowledged)
        state.observe("[+] BWM firmware uploaded; resetting the PM5 to re-sync the link...")
        #expect(state.progress == nil && state.phase == .rebooting)
        state.awaitReconnect()
        state.startVerification()
        #expect(state.phase == .verifying)
        try state.verify(uid: "pm5", runningVersion: "b450b13", expectedVersion: "b450b13")
        #expect(state.phase == .success)
    }

    @Test func chunkedCarriageReturnUploadEvidenceReachesParser() throws {
        let text = "[=] Uploading 12345 bytes of ESP firmware over the BWM link...\n\u{8}\u{1b}[2K\r[=] #### [ 9000 mV / 9 V / 12 Vmax ]\u{8}\u{1b}[2K\r[=] #### [ 12345 mV / 12 V / 12 Vmax ]\n"
        var parser = DeviceOutputParser()
        var state = BWMUpdateState()
        state.prepare(uid: "pm5", hash: "image")
        try state.begin(uid: "pm5", hash: "image")
        for byte in text.utf8 {
            for line in parser.append(Data([byte])) { state.observe(line) }
        }
        #expect(state.progress == 100)
    }

    @Test func unchangedCommandsSurviveRevisionDriftWhileChangedCommandsFailClosed() throws {
        let source = "int CmdStatus(const char *Cmd) { return read_status(Cmd); } int CmdVersion(const char *Cmd) { return read_version(Cmd); } static command_t CommandTable[] = { {\"status\", CmdStatus, AlwaysAvailable, \"status\"}, {\"version\", CmdVersion, AlwaysAvailable, \"version\"} };"
        let dispatch = "int CmdsParse(const command_t Commands[], const char *Cmd) { return dispatch(Cmd); }"
        func command(_ name: String, _ function: String) throws -> TerminalSourceReview.Command {
            let hash = TerminalSourceReview.hash(try #require(TerminalSourceReview.body(TerminalSourceReview.tokens(source), name: function)))
            return .init(file: "cmd.c", functions: [function: hash], routes: [.init(file: "cmd.c", table: "CommandTable", name: name, handler: function)])
        }
        let proof = TerminalSourceReview(sourceRevision: String(repeating: "a", count: 40), commonFiles: [:],
            dispatcher: TerminalSourceReview.hash(try #require(TerminalSourceReview.body(TerminalSourceReview.tokens(dispatch), name: "CmdsParse"))),
            commands: ["hw status": try command("status", "CmdStatus"), "hw version": try command("version", "CmdVersion")])
        var candidate = source + " int NewCommand(void) { return new_behavior(); }"
        let matched = try proof.matchingCommands { $0 == "cmd.c" ? candidate : dispatch }
        #expect(matched == ["hw status", "hw version"])
        #expect(TerminalCommandPolicy.classify("hw status", reviewedCommands: matched) == .readOnly)
        #expect(TerminalCommandPolicy.classify("hw brandnew", reviewedCommands: matched) == .unknown)
        candidate = candidate.replacingOccurrences(of: "read_status(Cmd)", with: "changed_parser(Cmd)")
        let changed = try proof.matchingCommands { $0 == "cmd.c" ? candidate : dispatch }
        #expect(changed == ["hw version"])
        #expect(TerminalCommandPolicy.classify("hw status", reviewedCommands: changed) == .unknown)
        #expect(throws: TerminalCommandError.unsafe) { try TerminalCommandPolicy.validate("hw status", reviewedCommands: changed) }
        #expect(try TerminalCommandPolicy.validate("hw status", readOnly: false, reviewedCommands: changed) == "hw status")
        candidate = source.replacingOccurrences(of: "\"status\", CmdStatus", with: "\"status\", CmdVersion")
        #expect(try !proof.matchingCommands { $0 == "cmd.c" ? candidate : dispatch }.contains("hw status"))
    }

    @Test func changedHelpAndOptionsInvalidateOnlyTheirCommand() throws {
        let original = "int CmdTest(const char *Cmd) { parser(\"Reads status\", \"--status\"); return read_only(Cmd); }"
        let body = try #require(TerminalSourceReview.body(TerminalSourceReview.tokens(original), name: "CmdTest"))
        let spaced = "int CmdTest(const char *Cmd) {  parser(\"Reads status\", \"--status\");\n return read_only(Cmd); }"
        #expect(TerminalSourceReview.hash(body) == TerminalSourceReview.hash(try #require(TerminalSourceReview.body(TerminalSourceReview.tokens(spaced), name: "CmdTest"))))
        for changed in [original.replacingOccurrences(of: "Reads status", with: "Writes status"), original.replacingOccurrences(of: "--status", with: "--write")] {
            #expect(TerminalSourceReview.hash(body) != TerminalSourceReview.hash(try #require(TerminalSourceReview.body(TerminalSourceReview.tokens(changed), name: "CmdTest"))))
        }
    }
}
