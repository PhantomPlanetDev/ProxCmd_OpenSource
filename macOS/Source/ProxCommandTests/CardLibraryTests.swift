import Foundation
import Testing
@testable import ProxCommand

struct CardLibraryTests {
    @Test @MainActor func sameT5577TraceWithDifferentCredentialsSavesTwoNamesWithoutOverwrite() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "LibraryTrace-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = CardLibrary(store: CardLibraryStore(rootURL: root))
        let trace = "E01500D0 E2B9DB3C"
        func save(_ name: String, _ credential: String) throws -> SavedCard {
            let scan = ScanResult(frequency: .lf, detection: .detected, technology: "HID Prox",
                                  primaryIdentifier: nil, identifierLabel: nil, rawOutput: "scan " + credential,
                                  command: .lfSearch, observedCredential: credential)
            let info = HIDProxCardInfo(technology: "HID Prox", physicalTrace: trace, chipType: "T55x7",
                                       modulation: "FSK2a", bitRate: "RF/50", observedCredential: credential,
                                       credentialCandidates: [], configuration: "00107060", page0: [], page1: [],
                                       rawOutput: "read " + credential)
            return try library.save(name: name, formFactor: "Card", scan: scan, information: info)
        }
        let first = try save("Work Card Test", "0000000000000020066C20C4")
        let second = try save("Pool Card Test", "0000000000000020066C20C5")
        #expect(first.id != second.id)
        #expect(first.identity == second.identity)
        #expect(CardLibrary(store: CardLibraryStore(rootURL: root)).cards.count == 2)
        #expect(library.cards.first(where: { $0.id == first.id })?.hidReadInformation?.observedCredential ==
                "0000000000000020066C20C4")
        #expect(throws: CardLibraryError.self) {
            try save("  work   CARD test  ", "0000000000000020066C20C6")
        }
        #expect(library.cards.count == 2)
    }

    @Test @MainActor func preservesSeparateRecordsForMatchingPhysicalIdentity() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "ProxCommandTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let dates = DateSequence([
            Date(timeIntervalSince1970: 1_000),
            Date(timeIntervalSince1970: 2_000)
        ])
        let library = CardLibrary(store: CardLibraryStore(rootURL: root), now: dates.next)
        let firstScan = ScanResult(frequency: .hf, detection: .detected, technology: "iCLASS / PicoPass",
                                   primaryIdentifier: "70 CF 52 1A FE FF 12 E0", identifierLabel: "CSN",
                                   rawOutput: "first scan evidence", command: .hfSearch)
        let firstInfo = IClassCardInfo(technology: "iCLASS / PicoPass", csn: "70 CF 52 1A FE FF 12 E0",
                                       credential: "iCLASS legacy", rawOutput: "first read evidence")
        let first = try library.save(name: "Apartment Fob", formFactor: "Fob",
                                     scan: firstScan, information: firstInfo)

        let secondScan = ScanResult(frequency: .hf, detection: .detected, technology: "iclass / picopass",
                                    primaryIdentifier: "70CF521AFEFF12E0", identifierLabel: "CSN",
                                    rawOutput: "updated scan evidence", command: .hfSearch)
        let secondInfo = IClassCardInfo(technology: "iCLASS / PicoPass", csn: "70CF521AFEFF12E0",
                                        credential: "iCLASS legacy", rawOutput: "updated read evidence")
        let second = try library.save(name: "Apartment Fob Clone", formFactor: "Fob",
                                       scan: secondScan, information: secondInfo)

        #expect(library.cards.count == 2)
        #expect(second.id != first.id)
        #expect(second.identity == first.identity)
        #expect(second.createdAt > first.createdAt)
        #expect(second.name == "Apartment Fob Clone")
        #expect(second.formFactor == "Fob")

        let directory = root.appending(path: first.id.uuidString, directoryHint: .isDirectory)
        #expect(try String(contentsOf: directory.appending(path: "scan-output.txt"), encoding: .utf8) == "first scan evidence")
        #expect(try String(contentsOf: directory.appending(path: "read-output.txt"), encoding: .utf8) == "first read evidence")
        #expect(FileManager.default.fileExists(atPath: directory.appending(path: "card.json").path))

        let reloaded = CardLibrary(store: CardLibraryStore(rootURL: root))
        #expect(reloaded.cards == library.cards)
        #expect(reloaded.cards.first(where: { $0.id == first.id })?.readInformation?.rawOutput == "first read evidence")
        #expect(reloaded.cards.first(where: { $0.id == second.id })?.readInformation?.rawOutput == "updated read evidence")
    }

    @Test @MainActor func requiresNameAndConsistentPhysicalIdentity() {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "ProxCommandTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = CardLibrary(store: CardLibraryStore(rootURL: root))
        let scan = ScanResult(frequency: .hf, detection: .detected, technology: "iCLASS / PicoPass",
                              primaryIdentifier: "AA BB", identifierLabel: "CSN",
                              rawOutput: "scan", command: .hfSearch)
        let information = IClassCardInfo(technology: "iCLASS / PicoPass", csn: "CC DD", rawOutput: "read")

        #expect(throws: CardLibraryError.self) {
            try library.save(name: "", formFactor: "Card", scan: scan, information: information)
        }
        #expect(throws: CardLibraryError.self) {
            try library.save(name: "Wrong Card", formFactor: "Card", scan: scan, information: information)
        }
        #expect(library.cards.isEmpty)
    }

    @Test @MainActor func savesAndReloadsBasicReadEvidenceWithoutChangingPhysicalIdentity() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "ProxCommandTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = CardLibrary(store: CardLibraryStore(rootURL: root))
        let scan = ScanResult(frequency: .lf, detection: .detected, technology: "EM410x",
                              primaryIdentifier: "0102030405", identifierLabel: "ID",
                              rawOutput: "LF scan evidence", command: .lfSearch)
        let read = BasicCardInfo(technology: "EM410x", identifier: "0102030405", identifierLabel: "ID",
                                 frequency: .lf, atqa: nil, sak: nil, clock: "RF/64",
                                 rawOutput: "LF read evidence")
        let saved = try library.save(name: "Entrance Fob", formFactor: "Fob", scan: scan, information: read)
        let reloaded = CardLibrary(store: CardLibraryStore(rootURL: root))
        #expect(reloaded.cards.first?.id == saved.id)
        #expect(reloaded.cards.first?.basicReadInformation == read)
        #expect(reloaded.cards.first?.scanRawOutput == scan.rawOutput)
        #expect(reloaded.cards.first?.identity.identifier == "0102030405")
        let mismatch = BasicCardInfo(technology: "EM410x", identifier: "0102030406", identifierLabel: "ID",
                                     frequency: .lf, atqa: nil, sak: nil, clock: nil, rawOutput: "changed")
        #expect(throws: CardLibraryError.self) {
            try library.save(name: "Other", formFactor: "Fob", scan: scan, information: mismatch)
        }
    }

    @Test @MainActor func loadsLegacyRecordWithoutFormFactor() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "ProxCommandTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        let directory = root.appending(path: id.uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let metadata = """
        {
          "createdAt" : "1970-01-01T00:16:40Z",
          "id" : "\(id.uuidString)",
          "identity" : {
            "frequency" : "HF",
            "identifier" : "AA BB CC DD",
            "technology" : "Legacy Technology"
          },
          "lastSeenAt" : "1970-01-01T00:16:40Z",
          "name" : "Legacy Item"
        }
        """
        try metadata.write(to: directory.appending(path: "card.json"), atomically: true, encoding: .utf8)
        try "legacy scan".write(to: directory.appending(path: "scan-output.txt"), atomically: true, encoding: .utf8)
        try "legacy read".write(to: directory.appending(path: "read-output.txt"), atomically: true, encoding: .utf8)

        let library = CardLibrary(store: CardLibraryStore(rootURL: root))
        #expect(library.cards.count == 1)
        #expect(library.cards.first?.formFactor == nil)
        #expect(library.cards.first?.name == "Legacy Item")
    }

    @Test @MainActor func migratesLegacyCardsDirectoryWithoutLosingEvidence() throws {
        let parent = FileManager.default.temporaryDirectory
            .appending(path: "ProxCommandMigration-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: parent) }
        let oldRoot = parent.appending(path: "Cards")
        let newRoot = parent.appending(path: "Library")
        let oldStore = CardLibraryStore(rootURL: oldRoot)
        let scan = ScanResult(frequency: .hf, detection: .detected, technology: "iCLASS / PicoPass",
                              primaryIdentifier: "70 CF 52 1A FE FF 12 E0", identifierLabel: "CSN",
                              rawOutput: "old scan", command: .hfSearch)
        let read = IClassCardInfo(technology: "iCLASS / PicoPass", csn: "70 CF 52 1A FE FF 12 E0",
                                  rawOutput: "old read")
        let oldLibrary = CardLibrary(store: oldStore)
        let saved = try oldLibrary.save(name: "Legacy", formFactor: "Card", scan: scan, information: read)
        let migrated = CardLibrary(store: CardLibraryStore(rootURL: newRoot, legacyRootURL: oldRoot))
        #expect(migrated.cards.first?.id == saved.id)
        #expect(migrated.cards.first?.scanRawOutput == "old scan")
        #expect(migrated.cards.first?.readRawOutput == "old read")
        #expect(FileManager.default.fileExists(atPath: newRoot.appending(path: saved.id.uuidString + "/card.json").path))
    }

    @Test @MainActor func discoversCustomFormFactorsAcrossDistinctSnapshots() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "ProxCommandTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = CardLibrary(store: CardLibraryStore(rootURL: root))
        #expect(library.formFactorChoices == ["Card", "Fob", "Sticker", "Other"])
        #expect(library.formFactorFilters == ["All", "Card", "Fob", "Sticker"])

        let first = try saveItem(identifier: "01", name: "Band One", selection: "Other",
                                 custom: " Wristband ", library: library)
        let second = try saveItem(identifier: "02", name: "Band Two", selection: "Other",
                                  custom: "wristband", library: library)
        #expect(first.formFactor == "Wristband")
        #expect(second.formFactor == "Wristband")
        #expect(library.formFactorChoices == ["Card", "Fob", "Sticker", "Wristband", "Other"])
        #expect(library.formFactorFilters == ["All", "Card", "Fob", "Sticker", "Wristband"])
        #expect(library.cards(matchingFormFactor: "WRISTBAND").count == 2)
        #expect(library.cards(matchingFormFactor: "Card").isEmpty)

        let updatedFirst = try saveItem(identifier: "01", name: "Band One Later", selection: "Fob",
                                        custom: "", library: library)
        #expect(updatedFirst.id != first.id)
        #expect(library.formFactorChoices.contains("Wristband"))
        _ = try saveItem(identifier: "02", name: "Band Two Later", selection: "Fob",
                         custom: "", library: library)
        #expect(library.formFactorChoices.contains("Wristband"))
        #expect(library.cards(matchingFormFactor: "Fob").count == 2)
        #expect(library.cards.count == 4)
    }

    @MainActor
    private func saveItem(identifier: String, name: String, selection: String,
                          custom: String, library: CardLibrary) throws -> SavedCard {
        let scan = ScanResult(frequency: .hf, detection: .detected, technology: "Test Technology",
                              primaryIdentifier: identifier, identifierLabel: "UID",
                              rawOutput: "scan \(identifier)", command: .hfSearch)
        let information = IClassCardInfo(technology: "Test Technology", csn: identifier,
                                         rawOutput: "read \(identifier)")
        return try library.save(name: name, formFactor: selection, customFormFactor: custom,
                                scan: scan, information: information)
    }
}

private final class DateSequence: @unchecked Sendable {
    private var dates: [Date]

    init(_ dates: [Date]) {
        self.dates = dates
    }

    func next() -> Date {
        dates.removeFirst()
    }
}
