import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct IClassKeyCheckTests {
    private let csn = "70 CF 52 1A FE FF 12 E0"
    private let output = """
    [usb|script] pm5 --> hf iclass chk
    [+] Reading tag CSN / CCNR...
    [+] CSN: 70 CF 52 1A FE FF 12 E0
    [+] CCNR: FF FF FF FF 00 00 00 00 00 00 00 00
    [=] Generating diversified keys
    [+] Searching for DEBIT key...
    [+] Found valid key FDCB5A52EA8F3090
    [+] time in iclass chk 1.0 seconds
    """

    private func command() throws -> SecurityCommand {
        let item = KeyDictionary(id: UUID(), name: "Known", family: .iclass, origin: .user,
                                 version: nil, upstreamRevision: nil,
                                 sha256: String(repeating: "a", count: 64), keyCount: 1,
                                 fileName: "keys.dic", cardID: nil, deviceIdentifier: nil,
                                 createdAt: Date())
        return try SecurityCommand(dictionary: item, fileURL: URL(fileURLWithPath: "/tmp/ProxCommand Keys/keys.dic"))
    }

    @Test func matchedKeyAndNoMatchAreDistinctAndPreserveRawOutput() throws {
        let command = try command()
        #expect(command.risk == .activeSecurity)
        #expect(command.clientCommand == "hf iclass chk -f \"/tmp/ProxCommand Keys/keys.dic\"")
        let matched = IClassKeyCheckParser.parse(output, expectedCSN: csn, command: command)
        #expect(matched.outcome == .matched("FDCB5A52EA8F3090"))
        #expect(matched.rawOutput == output)
        let noMatch = IClassKeyCheckParser.parse(output.replacingOccurrences(of: "[+] Found valid key FDCB5A52EA8F3090\n", with: ""),
                                                 expectedCSN: csn, command: command)
        #expect(noMatch.outcome == .noMatch)
    }

    @Test func changedCardAndMalformedOutputNeverProduceKey() throws {
        let command = try command()
        #expect(IClassKeyCheckParser.parse(output, expectedCSN: "00 00 00 00 00 00 00 01",
                                           command: command).outcome == .cardChanged)
        #expect(IClassKeyCheckParser.parse(output.replacingOccurrences(of: "[+] CSN: \(csn)", with: "[+] CSN: malformed"),
                                           expectedCSN: csn, command: command).outcome == .unknown)
        #expect(IClassKeyCheckParser.parse(output + "\n[!] aborted\n", expectedCSN: csn,
                                           command: command).outcome == .unknown)
        #expect(try TerminalCommandPolicy.validate("hf iclass chk -f keys.dic", readOnly: false) ==
                "hf iclass chk -f keys.dic")
        let item = KeyDictionary(id: UUID(), name: "Wrong", family: .mifareClassic, origin: .user,
                                 version: nil, upstreamRevision: nil, sha256: "hash", keyCount: 1,
                                 fileName: "keys.dic", cardID: nil, deviceIdentifier: nil,
                                 createdAt: Date())
        #expect(throws: SecurityCommandError.self) {
            try SecurityCommand(dictionary: item, fileURL: URL(fileURLWithPath: "/tmp/keys.dic"))
        }
        let supported = KeyDictionary(id: UUID(), name: "Known", family: .iclass, origin: .user,
                                      version: nil, upstreamRevision: nil, sha256: "hash", keyCount: 1,
                                      fileName: "keys.dic", cardID: nil, deviceIdentifier: nil,
                                      createdAt: Date())
        #expect(throws: SecurityCommandError.self) {
            try SecurityCommand(dictionary: supported, fileURL: URL(fileURLWithPath: "/tmp/unsafe;path/keys.dic"))
        }
        var disabled = supported
        disabled.enabled = false
        #expect(throws: SecurityCommandError.unsupportedDictionary) {
            try SecurityCommand(dictionary: disabled, fileURL: URL(fileURLWithPath: "/tmp/keys.dic"))
        }
    }
}
