import Foundation
import Testing
@testable import ProxCommand

struct IClassInfoParserTests {
    private func liveOutput() throws -> String {
        let url = try #require(Bundle(for: IClassFixtureBundle.self).url(forResource: "iclass-info-live", withExtension: "txt"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    @Test func parsesExactLiveInformation() throws {
        let raw = try liveOutput()
        let info = IClassInfoParser.parse(raw)
        #expect(info.technology == "iCLASS / PicoPass")
        #expect(info.csn == "70 CF 52 1A FE FF 12 E0")
        #expect(info.configuration == "12 FF FF FF 7F 1F FF 3C")
        #expect(info.epurse == "FF FF FF FF CD FC FF FF")
        #expect(info.applicationIssuerArea == "FF FF FF FF FF FF FF FF")
        #expect(info.applicationMode == "Application (locked)")
        #expect(info.securityState == "Secured page, keys not locked")
        #expect(info.memory == "2 KBits/2 App Areas ( 256 bytes )")
        #expect(info.credential == "iCLASS legacy")
        #expect(info.cardType == "PicoPass 2K")
        #expect(info.chip == "New silicon (No 14b support)")
        #expect(info.debitKeyState == "hidden")
        #expect(info.creditKeyState == "hidden")
        #expect(info.reportedAA1Key == nil)
        #expect(info.reportedAA2Key == "FDCB5A52EA8F3090")
        #expect(info.rawOutput == raw)
        #expect(info.command == .iclassInfo)
    }

    @Test func rejectsMissingMalformedDuplicateAndUnrelatedIdentity() throws {
        let raw = try liveOutput()
        for changed in [
            "[+] CSN: 70 CF 52 1A FE FF 12 E0 uid",
            raw.replacingOccurrences(of: "70 CF 52 1A FE FF 12 E0", with: "70 CF invalid"),
            raw.replacingOccurrences(of: "[+]     CSN:", with: "CSN:"),
            raw + raw,
            raw.replacingOccurrences(of: "[+]  Config:", with: "[+] CSN: 70 CF 52 1A FE FF 12 E0 uid\n[+] Config:"),
            raw.replacingOccurrences(of: "--> hf iclass info", with: "--> hf search")
        ] {
            let info = IClassInfoParser.parse(changed)
            #expect(info.csn == nil)
            #expect(info.technology == nil)
            #expect(info.configuration == nil)
            #expect(info.rawOutput == changed)
        }
    }

    @Test func retainsBothExplicitLiveCredentialCandidatesWithoutChoosing() throws {
        let url = try #require(Bundle(for: IClassFixtureBundle.self)
            .url(forResource: "iclass-info-decoded-excerpt", withExtension: "txt"))
        let excerpt = try String(contentsOf: url, encoding: .utf8)
        let raw = try liveOutput().replacingOccurrences(of: "[+]     AA2 Key...... FDCB5A52EA8F3090", with: excerpt)
        let info = IClassInfoParser.parse(raw)
        #expect(info.debitKeyState == "hidden")
        #expect(info.creditKeyState == "hidden")
        #expect(info.reportedAA1Key == "AEA684A6DAB23278")
        #expect(info.reportedAA2Key == nil)
        #expect(info.decodedCredentials.map(\.format) == ["H10301", "Indala 26-bit"])
        #expect(info.decodedCredentials.map(\.facilityCode) == ["165", "2640"])
        #expect(info.decodedCredentials.map(\.cardNumber) == ["1551", "1551"])
        #expect(info.decodedCredentials.allSatisfy { $0.parity == "ok" })
        #expect(info.logicalCredentialCandidates.map(\.formatName) == ["HID H10301", "Indala 26-bit"])
        #expect(info.logicalCredentialCandidates.map(\.bitLength) == [26, 26])
        #expect(info.logicalCredentialCandidates.map(\.facilityCode) == ["165", "2640"])
        #expect(info.logicalCredentialCandidates.allSatisfy { $0.source == "Reported by PM5" })
        #expect(info.rawOutput == raw)
        let malformed = raw.replacingOccurrences(of: "FC: 165", with: "FC: unknown")
        #expect(IClassInfoParser.parse(malformed).decodedCredentials.count == 1)
        let wrongSection = raw.replacingOccurrences(of: "Block 7 decoder", with: "Unsupported")
        #expect(IClassInfoParser.parse(wrongSection).decodedCredentials.isEmpty)
        #expect(IClassInfoParser.parse(try liveOutput()).decodedCredentials.isEmpty)
    }

    @Test func omitsUnrecognizedOptionalFieldsWithoutGuessing() throws {
        let raw = try liveOutput()
        let changed = raw.replacingOccurrences(of: "12 FF FF FF 7F 1F FF 3C", with: "INVALID")
            .replacingOccurrences(of: "PicoPass 2K", with: "Unknown chip")
            .replacingOccurrences(of: "credit key ( hidden )", with: "credit key ( unavailable )")
        let info = IClassInfoParser.parse(changed)
        #expect(info.csn != nil)
        #expect(info.configuration == nil)
        #expect(info.cardType == nil)
        #expect(info.creditKeyState == "unavailable")
        #expect(info.debitKeyState == "hidden")
        #expect(info.rawOutput == changed)
    }

    @Test @MainActor func cardChangesAndInterruptedReadsRemainDistinct() throws {
        let state = IClassReadState()
        state.allow(ScanResult(frequency: .hf, detection: .detected, technology: "iCLASS / PicoPass",
                               primaryIdentifier: "00 00 00 00 00 00 00 00", identifierLabel: "CSN",
                               rawOutput: "", command: .hfSearch))
        state.begin()
        let raw = try liveOutput()
        state.append(raw)
        state.complete()
        #expect(state.result?.rawOutput == raw)
        #expect(state.message == "Card changed. Run HF Scan again.")
        #expect(state.expectedCSN == nil)
        state.reset()
        state.begin()
        state.append("partial")
        state.interrupt()
        #expect(state.result == nil)
        #expect(state.output == "partial")
    }
}

private final class IClassFixtureBundle: NSObject {}
