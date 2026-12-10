import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct ProductFoundationTests {
    @Test func communityBrandUsesSeparateBundleAndLibraryStorageIdentity() {
        #expect(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String == "ProxCmd_ Open Source")
        #expect(Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String == "ProxCmd_ Open Source")
        #expect(Bundle.main.bundleIdentifier == "dev.singhsoftware.proxcmd.community")
        #expect(CardLibraryStore().rootURL.path.hasSuffix("/Application Support/ProxCmdCommunity/Library"))
    }

    @Test func sidebarPreferencesPersistReorderVisibilityAndMergeFutureDestinations() throws {
        let suite = "ProxCommandTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = AppPreferences(defaults: defaults)
        #expect(first.visibleSections.first == .home)
        #expect(first.visibleSections.map(\.rawValue) ==
                ["home", "scan", "cards", "compare", "write", "emulate", "device", "terminal"])
        #expect(AppSection(rawValue: "advanced") == nil)
        #expect(!first.visibleSections.contains(.keys))
        #expect(!first.visibleSections.contains(.sessions))
        #expect(!first.visibleSections.contains(.analyze))
        first.move(from: IndexSet(integer: 1), to: 4)
        first.setVisible(false, for: .scan)
        first.setVisible(false, for: .home)
        let reopened = AppPreferences(defaults: defaults)
        #expect(reopened.sidebarOrder == first.sidebarOrder)
        #expect(!reopened.visibleSections.contains(.scan))
        #expect(reopened.visibleSections.contains(.home))
        #expect(reopened.sidebarOrder.contains(.sessions))
        reopened.resetSidebar()
        #expect(reopened.sidebarOrder == AppSection.defaultOrder)
        #expect(reopened.visibleSections.contains(.scan))
        #expect(!reopened.sidebarOrder.map(\.rawValue).contains("achievements"))
    }

    @Test func removedSidebarDestinationsAreIgnored() throws {
        let suite = "ProxCommandTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let document = ["order": ["cards", "retired", "home"], "hidden": ["retired", "settings", "home"]]
        defaults.set(try JSONSerialization.data(withJSONObject: document), forKey: "sidebarPreferences")
        let preferences = AppPreferences(defaults: defaults)
        #expect(preferences.sidebarOrder.prefix(2) == [.cards, .home])
        #expect(preferences.visibleSections.contains(.home))
        #expect(!preferences.hiddenSections.contains(.settings))
    }

    @Test func terminalHistoryPersistsOnlyWhenEnabledAndCanBeCleared() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "history.json")
        let first = TerminalHistory(fileURL: file)
        first.record("hw version")
        #expect(!FileManager.default.fileExists(atPath: file.path))
        first.setPersistence(true)
        first.record("hf search")
        let reopened = TerminalHistory(fileURL: file)
        reopened.setPersistence(true)
        #expect(reopened.commands == ["hw version", "hf search"])
        #expect(reopened.search("HF") == ["hf search"])
        reopened.clear()
        #expect(reopened.commands.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func terminalLogsAndSnippetsPreserveRawTextWithoutExecution() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let logs = TerminalLogStore(directory: root)
        let raw = "[+] Card found\n  UID: 01 02\n"
        let saved = try logs.save(raw)
        #expect(try String(contentsOf: saved, encoding: .utf8) == raw)
        let exported = root.appending(path: "export.txt")
        try logs.export(raw, to: exported)
        #expect(try String(contentsOf: exported, encoding: .utf8) == raw)
        let snippetsFile = root.appending(path: "snippets.json")
        let snippets = TerminalSnippetStore(fileURL: snippetsFile)
        let metadata = try IcemanCommandMetadata(data: Data("""
        {"commands":{"hw version":{"command":"hw version","description":"Show device version"}}}
        """.utf8))
        try snippets.add(command: "hw version", metadata: metadata)
        #expect(TerminalSnippetStore(fileURL: snippetsFile).snippets.first?.command == "hw version")
        let id = try #require(snippets.snippets.first?.id)
        try snippets.rename(id, to: "Device Version")
        #expect(TerminalSnippetStore(fileURL: snippetsFile).snippets.first?.name == "Device Version")
        #expect(TerminalSnippetStore(fileURL: snippetsFile).snippets.first?.command == "hw version")
    }

    @Test func savedPromptRejectsUnknownCommandsWithoutChangingExistingData() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "terminal-snippets.json")
        let previous = TerminalSnippet(id: UUID(), name: "Old custom name", command: "hw version")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let original = try JSONEncoder().encode([previous])
        try original.write(to: file)
        let store = TerminalSnippetStore(fileURL: file)
        let metadata = try IcemanCommandMetadata(data: Data("""
        {"commands":{"hw version":{"command":"hw version","description":"Show device version"},
        "hf iclass dump":{"command":"hf iclass dump","description":"Dump iCLASS memory"}}}
        """.utf8))
        #expect(throws: TerminalSnippetError.self) {
            try store.add(command: "not a real command", metadata: metadata)
        }
        #expect(throws: TerminalSnippetError.self) {
            try store.add(command: "hf iclass wrbl -b 1", metadata: metadata)
        }
        #expect(throws: TerminalSnippetError.self) {
            try store.add(command: "hw version", metadata: nil)
        }
        #expect(try Data(contentsOf: file) == original)
        try store.add(command: "hf iclass dump --ns", metadata: metadata)
        #expect(store.snippets.map(\.command) == ["hw version", "hf iclass dump --ns"])
        #expect(store.snippets.first?.name == "Old custom name")
        #expect(TerminalSnippetStore(fileURL: file).snippets == store.snippets)
    }

    @Test func numericCaptureImportRetainsExactBytesAndDetectsOnlyStrictSamples() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appending(path: "samples.txt")
        let data = Data("1\n-2\n32767\n".utf8)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try data.write(to: source)
        let store = CaptureStore(rootURL: root.appending(path: "captures"))
        let record = try store.importFile(source, name: "Bench sample")
        #expect(record.format == .numericSamples)
        #expect(try store.verifiedData(for: record) == data)
        #expect(try store.load() == [record])
        let cardID = UUID()
        let linked = try store.link(record, to: cardID)
        #expect(linked.linkedCardID == cardID)
        #expect(try store.load() == [linked])
        #expect(NumericSampleParser.parse(Data("1\nnoise\n2".utf8)) == nil)
        try Data("changed".utf8).write(to: store.fileURL(for: record))
        #expect(throws: CaptureStoreError.self) { try store.verifiedData(for: record) }
    }

    @Test func researchSessionPersistsExplicitReferencesAndExports() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ResearchSessionStore(rootURL: root.appending(path: "sessions"))
        var session = try store.create(name: "Hotel Key Research")
        session.notes = "Compare only after recording both reads."
        session.references.append(ResearchReference(id: UUID(), kind: .card,
                                                    resourceID: UUID().uuidString, label: "Test card", linkedAt: Date()))
        try store.save(session)
        #expect(try store.load() == [session])
        let export = root.appending(path: "session-export.json")
        try store.export(session, to: export)
        #expect(try JSONDecoder().decode(ResearchSession.self, from: Data(contentsOf: export)) == session)
    }

    @Test func libraryDetailsSidecarDoesNotChangePhysicalIdentity() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cardID = UUID()
        let cardDirectory = root.appending(path: cardID.uuidString)
        try FileManager.default.createDirectory(at: cardDirectory, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: cardDirectory.appending(path: "card.json"))
        let store = LibraryRecordDetailsStore(libraryRootURL: root)
        #expect(try store.load(for: cardID) == LibraryRecordDetails())
        let details = LibraryRecordDetails(notes: "A physical test card", relationships: [
            LibraryRelationship(id: UUID(), kind: .sameCredential, relatedCardID: UUID(), createdAt: Date())
        ])
        try store.save(details, for: cardID)
        #expect(try store.load(for: cardID) == details)
    }

    @Test func libraryRecordExportPreviewImportRoundTripAndDuplicateGuard() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let card = SavedCard(id: UUID(), name: "Lab card", formFactor: "Card",
                             identity: PhysicalCardIdentity(technology: "ISO 14443-A", frequency: .hf,
                                                            identifier: "01 02 03 04"),
                             scanRawOutput: "scan raw\n", readRawOutput: "read raw\n",
                             createdAt: Date(), lastSeenAt: Date())
        let file = root.appending(path: "record.json")
        let exchange = LibraryExchangeStore()
        try exchange.export(card, to: file)
        #expect(try exchange.preview(file) == card)
        let library = CardLibrary(store: CardLibraryStore(rootURL: root.appending(path: "Library")))
        try library.importRecord(card)
        #expect(library.cards.count == 1)
        #expect(library.cards[0].identity == card.identity)
        #expect(library.cards[0].scanRawOutput == card.scanRawOutput)
        #expect(throws: CardLibraryError.self) { try library.importRecord(card) }
        let selfRelationship = LibraryRecordDetails(notes: "", relationships: [
            LibraryRelationship(id: UUID(), kind: .clone, relatedCardID: library.cards[0].id, createdAt: Date())
        ])
        #expect(throws: LibraryArtifactError.self) {
            try library.saveDetails(selfRelationship, for: library.cards[0].id)
        }
        let invalid = SavedCard(id: UUID(), name: "Invalid", identity:
                                PhysicalCardIdentity(technology: "ISO 14443-A", frequency: .hf, identifier: "  "),
                                scanRawOutput: "", readRawOutput: "", createdAt: Date(), lastSeenAt: Date())
        #expect(throws: LibraryExchangeError.self) { try library.importRecord(invalid) }
    }

    @Test func hostInspectorRejectsMalformedHexAndPreservesByteMeaning() throws {
        let data = try HostDataInspector.decodeHex("41 42:00 FF")
        #expect(data == Data([0x41, 0x42, 0x00, 0xFF]))
        let summary = try HostDataInspector.inspect(data)
        #expect(summary.byteCount == 4)
        #expect(summary.hexPreview == "41 42 00 FF")
        #expect(summary.textPreview == "AB..")
        #expect(throws: HostDataInspectorError.self) { try HostDataInspector.decodeHex("414") }
        #expect(throws: HostDataInspectorError.self) { try HostDataInspector.decodeHex("41GG") }
    }

    @Test func icemanMetadataSuggestionsNeverBypassTerminalPolicy() throws {
        let document = """
        {"commands":{"hw version":{"command":"hw version","description":"Show device version"},
        "hf iclass wrbl":{"command":"hf iclass wrbl","description":"Write a block"}}}
        """
        let metadata = try IcemanCommandMetadata(data: Data(document.utf8))
        #expect(metadata.suggestions(matching: "version").map(\.command) == ["hw version"])
        #expect(metadata.suggestions(matching: "write").map(\.command) == ["hf iclass wrbl"])
        #expect(metadata.entries["hf iclass wrbl"] != nil)
        #expect(throws: TerminalCommandError.self) { try TerminalCommandPolicy.validate("hf iclass wrbl -b 1 -d 0011223344556677") }
        let bundled = try #require(IcemanCommandMetadata.bundled())
        #expect(bundled.entries["hf search"] != nil)
        #expect(bundled.entry(for: "hf iclass dump --ns")?.command == "hf iclass dump")
        #expect(bundled.entry(for: "hf iclass madeup") == nil)
        #expect(bundled.entries["hf iclass wrbl"] != nil)
        #expect(bundled.entries.count > 900)
        #expect(bundled.entry(for: "hf iclass")?.description == "Lists available iCLASS commands.")
        #expect(bundled.entry(for: "hf iclass dump")?.description == "Reads accessible iCLASS card data and saves a dump.")
        let proxmark3 = try #require(IcemanCommandMetadata.bundled(for: .proxmark3))
        #expect(proxmark3.entry(for: "hf iclass dump --ns")?.command == "hf iclass dump")
        let iCopyX = try #require(IcemanCommandMetadata.bundled(for: .iCopyXFlash))
        #expect(iCopyX.entry(for: "hf search")?.command == "hf search")
        #expect(iCopyX.entry(for: "hf iclass dump --ns")?.command == "hf iclass dump")
    }

    @Test func simulatedTransportExercisesReadFlowWithoutFirmwareEligibility() async throws {
        let bundle = Bundle(for: ProductFixtureBundle.self)
        let version = try String(contentsOf: #require(bundle.url(forResource: "pm5-hw-version-live", withExtension: "txt")), encoding: .utf8)
        let scan = try String(contentsOf: #require(bundle.url(forResource: "iclass-hf-search-live", withExtension: "txt")), encoding: .utf8)
        let info = try String(contentsOf: #require(bundle.url(forResource: "iclass-info-live", withExtension: "txt")), encoding: .utf8)
        let transport = SimulatedDeviceTransport(fixtures: ["pm5-version": version, "iclass-scan": scan, "iclass-info": info])
        let connection = ConnectionModel(transport: transport, clientURL: URL(fileURLWithPath: "/usr/bin/true"),
                                         automaticallyConnect: false)
        connection.connect()
        try await Task.sleep(for: .milliseconds(20))
        #expect(connection.status == .connected)
        #expect(connection.activeEndpoint?.transport == .simulated)
        #expect(connection.deviceProfile?.isFirmwareManagementEligible == false)
        #expect(connection.reserveForFirmware() == nil)
        connection.execute(.hfSearch)
        try await Task.sleep(for: .milliseconds(20))
        #expect(connection.scanResult?.primaryIdentifier == "70 CF 52 1A FE FF 12 E0")
        connection.readCard()
        try await Task.sleep(for: .milliseconds(20))
        #expect(connection.cardRead.result?.csn == connection.scanResult?.primaryIdentifier)
        transport.simulateDisconnect()
        #expect(connection.status == .failed)
    }

    @Test func bundledSimulationFixturesLoadInApplicationBundle() async throws {
        let transport = SimulatedDeviceTransport()
        let connection = ConnectionModel(transport: transport, clientURL: URL(fileURLWithPath: "/usr/bin/true"),
                                         automaticallyConnect: false)
        connection.connect()
        try await Task.sleep(for: .milliseconds(20))
        #expect(connection.status == .connected)
        connection.execute(.hfSearch)
        try await Task.sleep(for: .milliseconds(20))
        #expect(connection.scanResult?.technology == "iCLASS / PicoPass")
        connection.readCard()
        try await Task.sleep(for: .milliseconds(20))
        #expect(connection.cardRead.result?.csn == "70 CF 52 1A FE FF 12 E0")
        connection.disconnect()
    }

    @Test func simulationKeepsNoTagAndMalformedStatesDistinct() async throws {
        let transport = SimulatedDeviceTransport()
        let connection = ConnectionModel(transport: transport, clientURL: URL(fileURLWithPath: "/usr/bin/true"),
                                         automaticallyConnect: false)
        connection.connect()
        try await Task.sleep(for: .milliseconds(20))
        transport.scenario = .noTag
        connection.execute(.lfSearch)
        try await Task.sleep(for: .milliseconds(20))
        #expect(connection.scanResult?.detection == .notDetected)
        transport.scenario = .malformed
        connection.execute(.hfSearch)
        try await Task.sleep(for: .milliseconds(20))
        #expect(connection.scanResult?.detection == .unknown)
        connection.disconnect()
        connection.connect()
        try await Task.sleep(for: .milliseconds(20))
        #expect(connection.status == .connected)
    }
}

private final class ProductFixtureBundle: NSObject {}
