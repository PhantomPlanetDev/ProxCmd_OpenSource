import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct TerminalConsensusTests {
    @Test func everyAuditedHelpFormIsPermitted() throws {
        let catalog = try #require(ReviewedTerminalCatalog.bundled)
        #expect(catalog.commands.count == 1125)
        #expect(ReviewedTerminalCatalog.helpForms.count == 2755)
        for form in ReviewedTerminalCatalog.helpForms {
            #expect(TerminalCommandPolicy.classify(form) == .readOnly, "\(form)")
            #expect(try TerminalCommandPolicy.validate(form) == form, "\(form)")
        }
    }

    @Test func namespacesNeverAuthorizeChildrenOrInjectedHelp() throws {
        for command in ["hf", "lf", "hw", "data", "analyse", "hf iclass", "hw bwm", "mem spiffs", "usart"] {
            #expect(try TerminalCommandPolicy.validate(command) == command)
            #expect(TerminalCommandPolicy.classify(command + " not-reviewed") == .unknown)
        }
        for command in ["hf iclass wrbl --help; hf search", "hf iclass wrbl --help | cat", "hf iclass --help & hw status", "hf iclass --help `x`", "hf iclass --help $x", "hf iclass --help\\x", "hf iclass --help\nhw version", "hf iclass wrbl --help --arbitrary", "!echo --help", "script run --help anything"] {
            #expect(throws: TerminalCommandError.unsafe) { try TerminalCommandPolicy.validate(command) }
        }
        #expect(try TerminalCommandPolicy.validate(" HF   ICLASS \t --help ") == "HF   ICLASS \t --help")
    }

    @Test func operationalPoliciesAndArgumentExceptions() throws {
        for command in ["hw version", "hw status", "hf iclass info", "hf iclass dump --ns", "hf mf view -f dump.bin", "data save -f capture", "trace save -f capture", "data norm", "prefs set color --off"] {
            #expect(TerminalCommandPolicy.classify(command) == .readOnly, "\(command)")
            #expect(try TerminalCommandPolicy.validate(command) == command)
        }
        for entry in ReviewedTerminalCatalog.entries.values where entry.basePolicy == .activeSecurity {
            let command = entry.command + " --operational-test"
            #expect(TerminalCommandPolicy.classify(command) == .activeSecurity)
            #expect(throws: TerminalCommandError.unsafe) { try TerminalCommandPolicy.validate(command) }
            #expect(try TerminalCommandPolicy.validate(command, readOnly: false) == command)
        }
        for command in ["hf iclass wrbl -b 1 -d 0011223344556677", "hf iclass restore -f dump.bin", "hf mf wipe --1k", "hf mfu setkey -k 0011", "hf mf sim --1k", "hf iclass sim -t 0", "hf iclass sniff --jam", "hf iclass sniff -j", "hf mf fchk --emu", "lf t55xx chk --all", "lf t55xx recoverpw --begin 1"] {
            #expect(TerminalCommandPolicy.classify(command) == .mutation, "\(command)")
            #expect(throws: TerminalCommandError.unsafe) { try TerminalCommandPolicy.validate(command) }
        }
        #expect(TerminalCommandPolicy.classify("hf iclass sniff") == .readOnly)
        #expect(TerminalCommandPolicy.classify("hf iclass sniff --ja") == .unknown)
        #expect(TerminalCommandPolicy.classify("hf iclass info --new-flag") == .unknown)
        #expect(TerminalCommandPolicy.classify("hf future command") == .unknown)
        #expect(try TerminalCommandPolicy.validate("hf future command", readOnly: false) == "hf future command")
    }

    @Test func bwmRulesDistinguishStatusFromModification() throws {
        for command in ["hw bwm", "hw bwm help", "hw bwm name", "hw bwm wifi status"] {
            #expect(try TerminalCommandPolicy.validate(command) == command)
        }
        for command in ["hw bwm name --set Reader", "hw bwm name Reader", "hw bwm wifi stop", "hw bwm wifi --ssid OpenNetwork", "hw bwm charge off", "hw bwm autooff on", "hw bwm setcap --mah 800", "hw bwm vchg", "hw bwm vchg --mv 4100"] {
            #expect(TerminalCommandPolicy.classify(command) == .mutation)
            #expect(throws: TerminalCommandError.unsafe) { try TerminalCommandPolicy.validate(command) }
        }
        for command in ["hw bwm upgrade -f firmware.bin", "hw bwm up -f firmware.bin", "hw bwm wifi --ssid Network --pwd secret", "hw bwm ble pairing on -k 123456"] {
            #expect(throws: TerminalCommandError.unsafe) { try TerminalCommandPolicy.validate(command, readOnly: false) }
        }
        #expect(TerminalCommandPolicy.classify("hw bwm wifi status trailing") == .mutation)
        #expect(ReviewedTerminalCatalog.entries["hw bwm ble"] == nil)
        #expect(ReviewedTerminalCatalog.entries["hw bwm powersave"] == nil)
    }

    @Test func catalogDescriptionsPreserveRawHelpAndResolveSavedCommands() throws {
        let metadata = try #require(IcemanCommandMetadata.bundled())
        #expect(metadata.entries.count == 1125)
        for command in ["hw bwm", "hw fpga config", "hw fpga help", "hw fpga pwrpwm", "mem", "mem spiffs", "usart"] {
            let entry = try #require(metadata.entries[command])
            #expect(!entry.description.isEmpty)
            #expect(entry.rawHelp?.isEmpty == false)
        }
        let entry = try #require(metadata.entry(for: "hf iclass"))
        #expect(entry.description == "Lists available iCLASS commands.")
        #expect(entry.originalDescription?.contains("ICLASS") == true)
        #expect(!entry.description.contains("\n"))
        #expect(metadata.entry(for: "hf iclass dump --ns")?.humanHelp?.contains("--ns") == true)
        #expect(metadata.entry(for: "hf iclass dump")?.usage?.contains("--ns") == true)
        #expect(!metadata.suggestions(matching: "available iCLASS").isEmpty)
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appending(path: "commands.json")
        let store = TerminalSnippetStore(fileURL: file)
        try store.add(command: "hf iclass", metadata: metadata)
        let saved = try #require(TerminalSnippetStore(fileURL: file).snippets.first)
        #expect(saved.command == "hf iclass")
        #expect(metadata.entry(for: saved.command)?.description == entry.description)
        #expect(!(try String(contentsOf: file, encoding: .utf8)).contains("humanDescription"))
    }

    @Test func securityRequiresOffAndKeyVaultRemainsIndependent() {
        #expect(!ReadOnlyCapability.permits(.keyCheck, readOnly: true))
        #expect(ReadOnlyCapability.permits(.keyCheck, readOnly: false))
        #expect(!ReadOnlyCapability.permits(CommandRisk.activeSecurity, readOnly: true))
        #expect(ReadOnlyCapability.permits(CommandRisk.activeSecurity, readOnly: false))
        #expect(ReadOnlyCapability.permits(.read, readOnly: true))
        #expect(ReadOnlyCapability.permits(.identify, readOnly: true))
    }

    @Test func changedExecutableDoesNotInheritReviewedPolicy() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("unreviewed client".utf8).write(to: file)
        #expect(!ReviewedTerminalCatalog.matchesExecutable(file))
    }
}
