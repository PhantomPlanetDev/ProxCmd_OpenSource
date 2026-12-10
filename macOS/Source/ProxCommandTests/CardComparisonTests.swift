import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct CardComparisonTests {
    private func card(identifier: String, number: String, configuration: String? = nil) -> SavedCard {
        let information = IClassCardInfo(technology: "iCLASS / PicoPass", csn: identifier,
                                         configuration: configuration, debitKeyState: "hidden",
                                         decodedCredentials: [IClassCredentialReport(format: "H10301",
                                                                                     facilityCode: "165",
                                                                                     cardNumber: number,
                                                                                     parity: "ok")], rawOutput: "read \(identifier)")
        return SavedCard(id: UUID(), name: "Card", identity: PhysicalCardIdentity(technology: "iCLASS / PicoPass",
                                                                                    frequency: .hf, identifier: identifier),
                         readInformation: information, scanRawOutput: "scan", readRawOutput: information.rawOutput,
                         createdAt: Date(), lastSeenAt: Date())
    }

    @Test func distinctPhysicalCardsCanHaveOverlappingReportedCredentials() {
        let result = CardComparisonService.compare(card(identifier: "AA", number: "1551"),
                                                   card(identifier: "BB", number: "1551"))
        #expect(result.hasComparableInformation)
        #expect(result.fields.first { $0.name == "Physical Identifier" }?.assessment == .different)
        #expect(result.fields.first { $0.name == "Candidates" }?.assessment == .same)
        #expect(result.fields.first { $0.name == "Kd / Debit Key" }?.assessment == .same)
        #expect(result.fields.first { $0.name == "Card Number" }?.assessment == .same)
        #expect(!result.fields.contains { $0.group == "Saved" || $0.group == "Evidence" })
    }

    @Test func samePhysicalTraceAtDifferentSavedTimesCanHaveDifferentCredentials() {
        let result = CardComparisonService.compare(card(identifier: "AA", number: "1551"),
                                                   card(identifier: "AA", number: "1552"))
        #expect(result.fields.first { $0.name == "Physical Identifier" }?.assessment == .same)
        #expect(result.fields.first { $0.name == "Card Number" }?.assessment == .different)
    }

    @Test func ambiguousHIDCandidatesDoNotBecomeDecodedFacilityOrCardNumber() {
        let candidates = [ScanCredentialCandidate(format: "H10301", facilityCode: "165", cardNumber: "1551", parity: "Valid"),
                          ScanCredentialCandidate(format: "Indala", facilityCode: "2640", cardNumber: "1551", parity: "Valid")]
        func ambiguous(_ trace: String) -> SavedCard {
            let info = HIDProxCardInfo(technology: "HID Prox", physicalTrace: trace, chipType: "T55x7",
                                       modulation: "FSK2a", bitRate: "RF/50", observedCredential: "0000000000000020066C20C4",
                                       credentialCandidates: candidates, configuration: "00107060", page0: [], page1: [], rawOutput: "read")
            return SavedCard(id: UUID(), name: trace, identity: PhysicalCardIdentity(technology: "T5577", frequency: .lf,
                                                                                    identifier: trace), hidReadInformation: info,
                             scanRawOutput: "scan", readRawOutput: "read", createdAt: .now, lastSeenAt: .now)
        }
        let result = CardComparisonService.compare(ambiguous("E01500D0 E2B9DB3C"),
                                                   ambiguous("E01500D0 E2B9DB3D"))
        #expect(result.fields.first { $0.name == "Candidates" }?.assessment == .same)
        #expect(result.fields.first { $0.name == "Raw Credential" }?.assessment == .same)
        #expect(!result.fields.contains { $0.name == "Facility Code" || $0.name == "Card Number" })
    }

    @Test func missingAndDifferentCandidateReportsRemainUnverified() {
        let left = card(identifier: "AA", number: "1551", configuration: "12 FF")
        let right = card(identifier: "BB", number: "1552", configuration: "12 FE")
        let result = CardComparisonService.compare(left, right)
        #expect(result.fields.first { $0.name == "Candidates" }?.assessment == .different)
        #expect(result.fields.first { $0.name == "Configuration" }?.assessment == .different)
        #expect(!result.fields.contains { $0.name == "Selected Dump Bytes" })
    }

    @Test func differentTechnologiesCanBeInspectedWithoutOverallVerdict() {
        let left = card(identifier: "AA", number: "1551")
        let right = SavedCard(id: UUID(), name: "Other",
                              identity: PhysicalCardIdentity(technology: "EM410x", frequency: .lf, identifier: "AA"),
                              readInformation: nil, scanRawOutput: "", readRawOutput: "",
                              createdAt: Date(), lastSeenAt: Date())
        let result = CardComparisonService.compare(left, right)
        #expect(result.fields.first { $0.name == "Technology" }?.assessment == .different)
        #expect(result.fields.first { $0.name == "Card Type" } == nil)
        #expect(result.fields.first { $0.name == "Candidates" }?.assessment == .unavailable)
    }

    @Test func selectedDumpComparisonUsesVerifiedMetadataSeparately() {
        let first = card(identifier: "AA", number: "1551")
        let second = card(identifier: "BB", number: "1551")
        let hash = String(repeating: "a", count: 64)
        let left = LibraryArtifact(id: UUID(), cardID: first.id, kind: .dump, name: "One",
                                   createdAt: Date(), technology: "iCLASS / PicoPass", frequency: .hf,
                                   physicalIdentifier: "AA", sourceArtifactID: nil, sourceFileName: "one.bin",
                                   fileName: "evidence.bin", byteCount: 4, sha256: hash, restoreVerified: false)
        let right = LibraryArtifact(id: UUID(), cardID: second.id, kind: .dump, name: "Two",
                                    createdAt: Date(), technology: "iCLASS / PicoPass", frequency: .hf,
                                    physicalIdentifier: "BB", sourceArtifactID: nil, sourceFileName: "two.bin",
                                    fileName: "evidence.bin", byteCount: 4, sha256: hash, restoreVerified: false)
        let result = CardComparisonService.compare(first, second, leftDump: left, rightDump: right)
        #expect(result.fields.first { $0.name == "Selected Dump Bytes" }?.assessment == .same)
        #expect(result.fields.first { $0.name == "Physical Identifier" }?.assessment == .different)
    }

    @Test func libraryRejectsDumpBoundToAnotherSavedRecord() {
        let root = FileManager.default.temporaryDirectory.appending(path: "Compare-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let library = CardLibrary(store: CardLibraryStore(rootURL: root))
        let first = card(identifier: "AA", number: "1551")
        let second = card(identifier: "BB", number: "1551")
        let foreign = LibraryArtifact(id: UUID(), cardID: UUID(), kind: .dump, name: "Foreign",
                                      createdAt: Date(), technology: "iCLASS / PicoPass", frequency: .hf,
                                      physicalIdentifier: "AA", sourceArtifactID: nil, sourceFileName: nil,
                                      fileName: "evidence.bin", byteCount: 1,
                                      sha256: String(repeating: "0", count: 64), restoreVerified: false)
        #expect(throws: LibraryArtifactError.self) {
            try library.compare(first, second, leftDump: foreign, rightDump: nil)
        }
    }
}
