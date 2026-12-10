import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct ScanResultParserTests {
    private let iclass = """
    [usb|script] pm5 --> hf search
    [|] Searching for iCLASS / PicoPass tag...
    [+] iCLASS / Picopass CSN: 62 51 4A 0C FE FF 12 E0

    [+] Valid iCLASS tag / PicoPass tag found
    """

    private let lfEmpty = """
    [usb|script] pm5 --> lf search
    [=] Note: False Positives ARE possible
    [=] Checking for known tags...
    [-] No known 125/134 kHz tags found!
    [=] Searching for auth LF and special cases...
    [=] Couldn't identify a chipset
    """

    @Test func parsesExactLiveIClassCapture() throws {
        let url = try #require(Bundle(for: ScanFixtureBundle.self)
            .url(forResource: "iclass-hf-search-live", withExtension: "txt"))
        let raw = try String(contentsOf: url, encoding: .utf8)
        let result = try #require(ScanResultParser.parse(raw, command: .hfSearch))
        #expect(result.detection == .detected)
        #expect(result.technology == "iCLASS / PicoPass")
        #expect(result.identifierLabel == "CSN")
        #expect(result.primaryIdentifier == "70 CF 52 1A FE FF 12 E0")
        #expect(result.rawOutput == raw)
        var decoder = DeviceOutputParser()
        let displayed = decoder.append(Data(raw.utf8)).joined(separator: "\n") + "\n" + decoder.finish()
        #expect(ScanResultParser.parse(displayed, command: .hfSearch)?.primaryIdentifier == result.primaryIdentifier)
    }

    @Test func recognizesCapturedHFNoTag() throws {
        let raw = "[usb|script] pm5 --> hf search\n[!] No known/supported 13.56 MHz tags found\n"
        let result = try #require(ScanResultParser.parse(raw, command: .hfSearch))
        #expect(result.detection == .notDetected)
        #expect(result.frequency == .hf)
        #expect(result.primaryIdentifier == nil)
        #expect(result.rawOutput == raw)
    }

    @Test func recognizesCapturedLFNoTag() throws {
        let result = try #require(ScanResultParser.parse(lfEmpty, command: .lfSearch))
        #expect(result.detection == .notDetected)
        #expect(result.frequency == .lf)
        #expect(result.command == .lfSearch)
    }

    @Test func parsesSourceVerifiedIClassCSN() throws {
        let result = try #require(ScanResultParser.parse(iclass, command: .hfSearch))
        #expect(result.detection == .detected)
        #expect(result.technology == "iCLASS / PicoPass")
        #expect(result.primaryIdentifier == "62 51 4A 0C FE FF 12 E0")
        #expect(result.identifierLabel == "CSN")
        #expect(result.rawOutput == iclass)
    }

    @Test func parsesSourceVerifiedStandardEM410x() throws {
        let raw = """
        [usb|script] pm5 --> lf search
        [+] EM 410x ID 0102030405
        [+] EM410x ( RF/64 )
        [=] -------- Possible de-scramble patterns ---------
        [+] Unique TAG ID      : 8040C020A0
        [+] Valid EM410x ID found!
        [=] Searching for auth LF and special cases...
        [=] Couldn't identify a chipset
        """
        let result = try #require(ScanResultParser.parse(raw, command: .lfSearch))
        #expect(result.detection == .detected)
        #expect(result.technology == "EM410x")
        #expect(result.primaryIdentifier == "0102030405")
        #expect(result.identifierLabel == "ID")
        #expect(result.rawOutput == raw)
    }

    @Test func recognizesHIDProxWithoutConflatingCredentialAndPhysicalIdentity() throws {
        let url = try #require(Bundle(for: ScanFixtureBundle.self)
            .url(forResource: "hid-prox-lf-search-source", withExtension: "txt"))
        let raw = try String(contentsOf: url, encoding: .utf8)
        let result = try #require(ScanResultParser.parse(raw, command: .lfSearch))
        #expect(result.detection == .detected)
        #expect(result.technology == "HID Prox")
        #expect(result.chipset == "T55xx")
        #expect(result.primaryIdentifier == nil)
        #expect(result.observedCredential == "000000000000000000000000")
        #expect(result.credentialCandidates.count == 2)
        #expect(result.credentialCandidates[0].format == "HID H10301 26-bit")
        #expect(result.credentialCandidates[0].facilityCode == "165")
        #expect(result.credentialCandidates[1].cardNumber == "1551")
        #expect(result.rawOutput == raw)
    }

    @Test func rejectsIncompleteHIDProxResult() {
        let raw = "[+] Valid HID Prox ID found!\n[+] Chipset... T55xx"
        #expect(ScanResultParser.parse(raw, command: .lfSearch)?.detection == .unknown)
        #expect(ScanResultParser.parse(raw, command: .hfSearch)?.detection == .unknown)
    }

    @Test func malformedUnsupportedAndConflictingResultsStayUnknown() {
        let inputs = [
            "",
            "[|] Searching for iCLASS / PicoPass tag...",
            "help: [+] Valid iCLASS tag / PicoPass tag found",
            iclass.replacingOccurrences(of: "62 51 4A 0C FE FF 12 E0", with: "62 51 XX"),
            iclass.replacingOccurrences(of: "[+] Valid iCLASS tag / PicoPass tag found", with: ""),
            iclass + "\n[+] Valid ISO 14443-A tag found",
            iclass + "\n[!] No known/supported 13.56 MHz tags found",
            iclass + "\n" + iclass,
            iclass + "\n[+] iCLASS / Picopass CSN: invalid",
            iclass.replacingOccurrences(of: "hf search", with: "hw version"),
            "[+] Valid ISO 14443-A tag found\n[+] UID: 01 02 03 04"
        ]
        for raw in inputs {
            let result = ScanResultParser.parse(raw, command: .hfSearch)
            #expect(result?.detection == .unknown)
            #expect(result?.rawOutput == raw)
            #expect(result?.technology == nil)
        }
    }

    @Test func ambiguousLFNoTagAndWrongFrequencyStayUnknown() {
        #expect(ScanResultParser.parse("[-] No known 125/134 kHz tags found!", command: .lfSearch)?.detection == .unknown)
        #expect(ScanResultParser.parse(lfEmpty + "\n[+] Chipset detected", command: .lfSearch)?.detection == .unknown)
        #expect(ScanResultParser.parse(iclass, command: .lfSearch)?.detection == .unknown)
        #expect(ScanResultParser.parse(lfEmpty, command: .hfSearch)?.detection == .unknown)
        #expect(ScanResultParser.parse(iclass, command: .version) == nil)
    }
}

private final class ScanFixtureBundle: NSObject {}
