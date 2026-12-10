import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct BasicCardInfoParserTests {
    private let hfScan = "[usb|script] pm5 --> hf search\n[+] UID: 04 11 22 33 44 55 66 ( double )\n[+] ATQA: 00 44\n[+] SAK: 00 [2]\n[+] Valid ISO 14443-A tag found\n"
    private let hfRead = "[usb|script] pm5 --> hf 14a info\n[=] ---------- ISO14443-A Information ----------\n[+] UID: 04 11 22 33 44 55 66 ( double )\n[+] ATQA: 00 44\n[+] SAK: 00 [2]\n"
    private let lfRead = "[usb|script] pm5 --> lf em 410x reader\n[+] EM 410x ID 0102030405\n[+] EM410x ( RF/64 )\n"

    @Test func sourceDerivedISO14443AOutputKeepsIdentityAndEvidence() throws {
        let scan = try #require(ScanResultParser.parse(hfScan, command: .hfSearch))
        #expect(scan.detection == .detected)
        #expect(scan.technology == "ISO 14443-A")
        #expect(scan.primaryIdentifier == "04 11 22 33 44 55 66")
        let read = try #require(BasicCardInfoParser.parse(hfRead, command: .iso14443AInfo))
        #expect(read.identifier == scan.primaryIdentifier)
        #expect(read.atqa == "00 44")
        #expect(read.sak == "00")
        #expect(read.rawOutput == hfRead)
    }

    @Test func sourceDerivedEM410xReadKeepsEvidence() throws {
        let read = try #require(BasicCardInfoParser.parse(lfRead, command: .em410xReader))
        #expect(read.technology == "EM410x")
        #expect(read.identifier == "0102030405")
        #expect(read.clock == "RF/64")
        #expect(read.rawOutput == lfRead)
    }

    @Test func malformedAndConflictingResultsFailClosed() {
        #expect(BasicCardInfoParser.parse(hfRead.replacingOccurrences(of: "04 11 22 33 44 55 66", with: "04 11 XX"), command: .iso14443AInfo) == nil)
        #expect(BasicCardInfoParser.parse(hfRead + "[+] UID: 04 11 22 33 44 55 66\n", command: .iso14443AInfo) == nil)
        #expect(BasicCardInfoParser.parse(hfRead.replacingOccurrences(of: "hf 14a info", with: "hw version"), command: .iso14443AInfo) == nil)
        #expect(BasicCardInfoParser.parse(lfRead + "[+] EM 410x ID 0102030406\n", command: .em410xReader) == nil)
        #expect(ScanResultParser.parse(hfScan + "[+] Valid iCLASS tag / PicoPass tag found\n", command: .hfSearch)?.detection == .unknown)
    }
}
