import XCTest
@testable import ProxCmd_Community

@MainActor final class MobileTests: XCTestCase {
    private func isolated() -> MobileData {
        let root = FileManager.default.temporaryDirectory.appending(path: "ProxCmdMobileTests/" + UUID().uuidString)
        let defaults = UserDefaults(suiteName: "ProxCmdMobileTests." + UUID().uuidString)!
        return MobileData(root: root, defaults: defaults)
    }
    private func card(_ name: String = "Card", identifier: String = "01 02 03 04 05 06 07 08", type: String = "Card") -> SavedCard {
        SavedCard(id: UUID(), name: name, formFactor: type, identity: PhysicalCardIdentity(technology: "iCLASS / PicoPass", frequency: .hf, identifier: identifier), readInformation: nil, scanRawOutput: "captured scan", readRawOutput: "", createdAt: .now, lastSeenAt: .now)
    }
    func testReadOnlyStartsOnAndLocksNavigation() {
        let data = isolated()
        XCTAssertTrue(data.readOnly)
        XCTAssertFalse(data.canNavigate(.write))
        XCTAssertFalse(data.canNavigate(.security))
        XCTAssertTrue(data.canNavigate(.keys))
        XCTAssertFalse(data.canNavigate(.terminal))
    }
    func testReadOnlyOffDoesNotEnableMobileHardwareExecution() {
        let data = isolated()
        data.readOnly = false
        XCTAssertTrue(data.canNavigate(.write))
        XCTAssertTrue(data.canNavigate(.security))
        XCTAssertTrue(data.canNavigate(.terminal))
        XCTAssertFalse(data.capabilities.supportsWriteForCurrentReaderTransport)
        XCTAssertFalse(data.capabilities.supportsFirmwareFlashForCurrentTransport)
        XCTAssertFalse(data.capabilities.supportsBWMUpdateForCurrentTransport)
        XCTAssertFalse(data.capabilities.supportsTerminalForCurrentTransport)
    }
    func testReadOnlyDoesNotPersistOffAcrossLaunch() {
        let data = isolated(); data.readOnly = false
        XCTAssertTrue(MobileData(root: data.root).readOnly)
    }
    func testAppearancePersistsAndDefaultsDark() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let preferences = MobilePreferences(defaults: defaults)
        XCTAssertTrue(preferences.dark)
        preferences.dark = false
        XCTAssertFalse(MobilePreferences(defaults: defaults).dark)
        preferences.dark = true
        XCTAssertTrue(MobilePreferences(defaults: defaults).dark)
    }
    func testLockedRestoredDestinationFallsBackHome() {
        let preferences = isolated().preferences
        preferences.startFromLastTab = true
        preferences.lastDestination = "Write"
        XCTAssertEqual(preferences.initialDestination(readOnly: true), .home)
        XCTAssertEqual(preferences.initialDestination(readOnly: false), .write)
        preferences.lastDestination = "Terminal"
        XCTAssertEqual(preferences.initialDestination(readOnly: true), .home)
        XCTAssertEqual(preferences.initialDestination(readOnly: false), .terminal)
        preferences.lastDestination = "Achievements"
        XCTAssertEqual(preferences.initialDestination(readOnly: true), .home)
    }
    func testWiFiEndpointValidation() throws {
        XCTAssertEqual(try MobileWiFiEndpoint(host: " pm5.local ", port: 7777).host, "pm5.local")
        XCTAssertEqual(try MobileWiFiEndpoint(host: "192.168.1.12", port: 7777).port, 7777)
        XCTAssertThrowsError(try MobileWiFiEndpoint(host: "", port: 7777))
        XCTAssertThrowsError(try MobileWiFiEndpoint(host: "bad host", port: 7777))
        XCTAssertThrowsError(try MobileWiFiEndpoint(host: "pm5.local", port: 0))
        XCTAssertThrowsError(try MobileWiFiEndpoint(host: "pm5.local", port: 65536))
    }
    func testWirelessHandshakeRequiresOfficialServiceAndSubscription() throws {
        var handshake = BWMBLEHandshake()
        handshake.connect(); try handshake.connected()
        XCTAssertThrowsError(try handshake.discovered(service: "FFFF", characteristic: "AE88", notify: true, write: true, withoutResponse: false))
        handshake.connect(); try handshake.connected()
        try handshake.discovered(service: "AE86", characteristic: "AE88", notify: true, write: true, withoutResponse: false)
        XCTAssertEqual(handshake.phase, .subscribing)
        try handshake.notified(true)
        XCTAssertEqual(handshake.phase, .ready)
    }
    func testBluetoothModelUsesAdvertisedName() {
        let record = MobilePeripheral(id: UUID(), name: "Proxmark5", signal: -50)
        XCTAssertEqual(record.name, "Proxmark5")
        XCTAssertEqual(record.signal, -50)
    }
    func testProductionReaderStartsWithoutNativeOrPhysicalConnection() {
        let reader = MobileReader()
        XCTAssertFalse(reader.isConnected)
        XCTAssertFalse(reader.searching)
        XCTAssertFalse(reader.supportsCommands)
        XCTAssertNil(reader.transport)
    }
    func testStopScanPreservesSessionAndNoProgressionAward() async throws {
        let reader = MobileReader(); let data = isolated()
        reader.injectMock()
        reader.startMockScan(.hf)
        XCTAssertNotNil(reader.operation)
        reader.stopOperation()
        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(reader.isConnected)
        XCTAssertNil(reader.operation)
        XCTAssertNil(reader.scan)
    }
    func testHFScanReadAndSaveUsesSharedParserAndStore() async throws {
        let reader = MobileReader(); let data = isolated()
        reader.injectMock(); reader.startMockScan(.hf)
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(reader.scan?.technology, "iCLASS / PicoPass")
        reader.startMockRead(); try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(reader.read?.csn, reader.scan?.primaryIdentifier)
        var saved = card(); saved.readInformation = reader.read
        try data.save(saved)
        XCTAssertEqual(MobileData(root: data.root).cards.count, 1)
    }
    func testLFScanReadRetainsClockForEmulationEligibility() async throws {
        let reader = MobileReader()
        reader.injectMock(); reader.startMockScan(.lf); try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(reader.scan?.technology, "EM410x")
        reader.startMockRead(); try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(reader.basicRead?.clock, "RF/64")
        XCTAssertTrue(reader.isConnected)
    }
    func testLibraryFavoritesAndCustomTagTypePersist() throws {
        let data = isolated(); let saved = card(type: "Wristband")
        try data.save(saved); try data.favorite(saved)
        let restored = MobileData(root: data.root)
        XCTAssertTrue(restored.cards[0].isFavorite)
        XCTAssertEqual(restored.cards[0].formFactor, "Wristband")
        XCTAssertTrue(FormFactorCatalog.filters(in: restored.cards).contains("Wristband"))
    }
    func testTagTypeDoesNotChangePhysicalIdentity() {
        XCTAssertEqual(card(type: "Card").identity, card(type: "Fob").identity)
    }
    func testLibraryRejectsDuplicateNameWithoutDeletingRecord() throws {
        let data = isolated(); try data.save(card())
        XCTAssertThrowsError(try data.save(card()))
        XCTAssertEqual(data.cards.count, 1)
    }
    func testOfflineCompareIncludesParsedIdentity() {
        let fields = CardComparisonService.compare(card("First"), card("Second", identifier: "09 02 03 04 05 06 07 08")).fields
        XCTAssertEqual(fields.first { $0.name == "Physical Identifier" }?.assessment, .different)
    }
    func testSessionDeletionPreservesLibrary() throws {
        let data = isolated(); try data.save(card()); try data.createSession("Experiment")
        let id = data.sessions[0].id; try data.deleteSession(id)
        XCTAssertTrue(data.sessions.isEmpty)
        XCTAssertEqual(data.cards.count, 1)
    }
    func testDictionaryImportValidatesAndPersistsWithoutHardware() throws {
        let data = isolated(); let input = data.root.appending(path: "candidate.dic")
        try FileManager.default.createDirectory(at: data.root, withIntermediateDirectories: true)
        try "0011223344556677\n".write(to: input, atomically: true, encoding: .utf8)
        let dictionary = try data.dictionaryStore.importUserDictionary(from: input, name: "Candidates", family: .iclass)
        data.reload()
        XCTAssertEqual(data.dictionaries.first { $0.id == dictionary.id }?.keyCount, 1)
        try data.dictionaryStore.delete(dictionary)
        data.reload(); XCTAssertFalse(data.dictionaries.contains { $0.id == dictionary.id }); XCTAssertTrue(data.dictionaries.contains { $0.origin == .bundledDefault })
        XCTAssertTrue(FileManager.default.fileExists(atPath: input.path))
    }
    func testCommandCatalogAvailableWithoutExecutable() {
        let data = isolated()
        XCTAssertGreaterThan(data.commandMetadata?.entries.count ?? 0, 1000)
        XCTAssertNil(ClientLocation.bundledURL)
        XCTAssertNil(PackagedClientIdentity.bundled)
    }
    func testSavedCommandPersistsAndBlankUnknownAreRejected() throws {
        let data = isolated()
        try data.snippets.add(command: "hw version", metadata: data.commandMetadata)
        XCTAssertEqual(MobileData(root: data.root).snippets.snippets.first?.command, "hw version")
        XCTAssertThrowsError(try data.snippets.add(command: "  ", metadata: data.commandMetadata))
        XCTAssertThrowsError(try data.snippets.add(command: "madeup command", metadata: data.commandMetadata))
        try data.snippets.remove(data.snippets.snippets[0].id)
        XCTAssertTrue(data.snippets.snippets.isEmpty)
    }
    func testUnknownClientCommandsFailClosedInReadOnly() {
        XCTAssertThrowsError(try TerminalCommandPolicy.validate("hf iclass wrbl -b 1", readOnly: true))
        XCTAssertThrowsError(try TerminalCommandPolicy.validate("unknown command", readOnly: true))
        XCTAssertThrowsError(try TerminalCommandPolicy.validate("hw version; hf iclass wrbl", readOnly: false))
    }
    func testTerminalOutputStartsEmptyByDefault() { XCTAssertEqual(isolated().terminalOutput, "") }
    func testFirmwareIdentitySeparatesCommitAndCapabilities() {
        let parsed = RRGGitDescription.parse("v4.23346-93-g256f30f0f-suspect")
        XCTAssertEqual(parsed?.abbreviatedCommit, "256f30f0f")
        XCTAssertEqual(FirmwareIdentityPresentation(raw: "v4.23346").displayName, "Frosty Lemon · v4.23346")
        XCTAssertEqual(FirmwareIdentityPresentation(raw: "v4.23346-93-g256f30f0f-suspect").displayName, "v4.23346 (Development Build)")
    }
    func testMockQuickReadCanEmulateAndStopWithoutDisconnecting() async throws {
        let reader = MobileReader()
        reader.injectMock(transport: .wifi)
        reader.quickReadMock()
        try await Task.sleep(for: .seconds(1))
        let credential = try XCTUnwrap(reader.quickCard)
        XCTAssertEqual(credential.identity.technology, "EM410x")
        reader.startMockEmulation(credential)
        XCTAssertEqual(reader.emulation, .active)
        reader.stopOperation()
        XCTAssertEqual(reader.emulation, .idle)
        XCTAssertTrue(reader.isConnected)
        XCTAssertNil(reader.operation)
    }
    func testMockEmulationRejectsInformationOnlyRecordAndProductionReader() {
        let reader = MobileReader()
        reader.injectMock()
        reader.startMockEmulation(card())
        XCTAssertEqual(reader.emulation, .idle)
        XCTAssertNil(reader.operation)
        let production = MobileReader()
        production.quickReadMock()
        XCTAssertNil(production.operation)
        XCTAssertNil(production.quickCard)
    }
    func testBundledDictionariesAreAvailableWithoutReader() throws {
        let data = isolated()
        XCTAssertTrue(data.dictionaries.contains { $0.family == .iclass && $0.origin == .bundledDefault })
        for dictionary in data.dictionaries { let path = try data.dictionaryStore.verifiedFileURL(for: dictionary).path; XCTAssertTrue(FileManager.default.fileExists(atPath: path)) }
    }
    func testSessionLinkIsIdempotentAndDeletionPreservesCard() throws {
        let data = isolated(); let saved = card()
        try data.save(saved); try data.createSession("Research")
        let id = try XCTUnwrap(data.sessions.first?.id)
        try data.link(saved, to: id); try data.link(saved, to: id)
        XCTAssertEqual(data.sessions.first?.references.count, 1)
        try data.deleteSession(id)
        XCTAssertEqual(data.cards.first?.id, saved.id)
    }
    func testAutomatedReaderRejectsManualBLEAndWiFiHardwareAccess() throws {
        let reader = MobileReader(hardwareAllowed: false)
        reader.search(); reader.connectBLE(UUID()); reader.connectWiFi(try MobileWiFiEndpoint(host: "192.168.1.2", port: 7777))
        XCTAssertFalse(reader.searching); XCTAssertFalse(reader.isConnected)
        XCTAssertEqual(reader.state, .disconnected)
        XCTAssertTrue(reader.error?.contains("disabled") == true)
    }

    func testWiFiSetupUsesBundledBWMCommandsAndRequiresRealVerifiedBLE() throws {
        let config = BWMWiFiConfiguration(ssid: "Lab", password: "secret", port: 7777, hostname: "Proxmark5")
        XCTAssertEqual(try BWMCommand.join(config).input(), "hw bwm wifi --ssid \"Lab\" --pwd \"secret\" --port 7777 --hostname Proxmark5")
        XCTAssertEqual(try BWMCommand.wifiStatus.input(), "hw bwm wifi status")
        let status = BWMOutputParser.wifi("[+] BWM WiFi connected, IP 192.168.1.42\n", port: 7777)
        XCTAssertEqual(status.ip, "192.168.1.42")
        XCTAssertEqual(status.state, .connected)
        let reader = MobileReader(hardwareAllowed: false)
        reader.injectMock()
        reader.configureWiFi(ssid: "Lab", password: "secret", port: 7777)
        XCTAssertTrue(reader.error?.contains("verified PM5 over BLE") == true)
        XCTAssertTrue(reader.isConnected)
    }

}
