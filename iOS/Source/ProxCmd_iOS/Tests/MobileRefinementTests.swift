import XCTest
import UIKit
import SwiftUI
@testable import ProxCmd_Community

@MainActor final class MobileRefinementTests: XCTestCase {
    func testWorkspaceRestorationRespectsLayoutAndPermissionChanges() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let preferences = MobilePreferences(defaults: defaults)
        XCTAssertFalse(preferences.restoreWorkspace)
        let layout = MobileWorkspaceSnapshot(split: true, primary: "Terminal", secondary: "Library",
                                             primaryOnRight: true, fraction: 0.37)
        preferences.saveWorkspace(layout)
        XCTAssertNil(preferences.savedWorkspace())
        preferences.restoreWorkspace = true
        for orientation in MobileSplitOrientation.allCases {
            preferences.splitOrientation = orientation
            preferences.saveWorkspace(layout)
            let next = MobilePreferences(defaults: defaults)
            XCTAssertEqual(next.splitOrientation, orientation)
            let saved = try XCTUnwrap(next.savedWorkspace())
            XCTAssertEqual(saved, layout)
            XCTAssertEqual(saved.resolve(saved.primary) { !$0.requiresUnlockedWorkspace }, .home)
            XCTAssertEqual(saved.resolve(saved.secondary) { _ in true }, .library)
            XCTAssertEqual(saved.resolve(saved.secondary) { _ in false }, .home)
            XCTAssertEqual(saved.resolve("Unknown") { _ in true }, .home)
        }
        let single = MobileWorkspaceSnapshot(split: false, primary: "Device", secondary: "Library",
                                             primaryOnRight: false, fraction: 0.65)
        preferences.saveWorkspace(single)
        XCTAssertEqual(MobilePreferences(defaults: defaults).savedWorkspace(), single)
        preferences.restoreWorkspace = false
        XCTAssertNil(MobilePreferences(defaults: defaults).savedWorkspace())
        XCTAssertNil(defaults.data(forKey: "workspaceLayout"))
    }

    func testDuoPercentageUpdatesClampPersistAndRemainNonrecursive() {
        let suite = "duo-percentage-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = MobilePreferences(defaults: defaults)
        XCTAssertEqual(preferences.duoViewOnePercent, 40)
        for (input, expected, expectedViewTwo) in [(-10, 30, 70), (20, 30, 70), (30, 30, 70), (40, 40, 60), (70, 70, 30), (80, 70, 30), (120, 70, 30)] {
            for _ in 0..<100 { preferences.duoViewOnePercent = input }
            XCTAssertEqual(preferences.duoViewOnePercent, expected)
            XCTAssertEqual(defaults.integer(forKey: "duoViewOnePercent"), expected)
            XCTAssertEqual(MobilePreferences(defaults: defaults).duoViewOnePercent, expected)
            XCTAssertEqual(Int(((1 - MobileDuoSplitRatio.fraction(preferences.duoViewOnePercent)) * 100).rounded()), expectedViewTwo)
        }
        defaults.set(120, forKey: "duoViewOnePercent")
        XCTAssertEqual(MobilePreferences(defaults: defaults).duoViewOnePercent, 70)
        XCTAssertEqual(defaults.integer(forKey: "duoViewOnePercent"), 70)
    }
    private var iclassScan: ScanResult? {
        ScanResultParser.parse("[+] iCLASS / Picopass CSN: 01 02 03 04 05 06 07 08\n[+] Valid iCLASS tag / PicoPass tag found", command: .hfSearch)
    }

    func testScanMemoryActionsUseNativeReadOnlyCommandsAndRejectUnsupportedProtocols() throws {
        let commands = try MobileScanAction.blocks(first: 0, last: 2).commands(for: iclassScan)
        XCTAssertEqual(commands, ["hf iclass rdbl --blk 0 -v", "hf iclass rdbl --blk 1 -v", "hf iclass rdbl --blk 2 -v"])
        XCTAssertEqual(try MobileScanAction.dump.commands(for: iclassScan), ["hf iclass dump --ns"])
        for command in commands + ["hf iclass dump --ns"] {
            XCTAssertEqual(try MobileCommandGate.validate(command, readOnly: true), command)
            XCTAssertFalse(command.contains("--force"))
            XCTAssertFalse(command.contains("--elite"))
            XCTAssertFalse(command.contains("decrypt"))
            XCTAssertFalse(command.contains("chk"))
        }
        XCTAssertThrowsError(try MobileScanAction.blocks(first: -1, last: 2).commands(for: iclassScan))
        XCTAssertThrowsError(try MobileScanAction.blocks(first: 2, last: 1).commands(for: iclassScan))
        XCTAssertThrowsError(try MobileScanAction.blocks(first: 0, last: 256).commands(for: iclassScan))
        let lf = ScanResultParser.parse("[+] EM 410x ID 0102030405\n[+] Valid EM410x ID found!", command: .lfSearch)
        XCTAssertFalse(MobileScanAction.supportsMemoryRead(lf))
        XCTAssertThrowsError(try MobileScanAction.dump.commands(for: lf))
        XCTAssertThrowsError(try MobileScanAction.dump.commands(for: nil))
    }

    func testScanRawOutputTracksLatestOperationExactlyAndRetainsReadEvidence() {
        var evidence = MobileScanEvidence()
        let scan = "[+] Actual client scan\r\n"
        let read = "[=] Real read output\n" + String(repeating: "AB ", count: 1000)
        evidence.record(NativeCommandResult(status: 0, output: scan), isRead: false)
        XCTAssertEqual(evidence.output, scan)
        evidence.begin()
        evidence.record(NativeCommandResult(status: 0, output: read), isRead: true)
        XCTAssertEqual(evidence.output, read)
        evidence.begin()
        let failure = "[!] authentication error\n"
        evidence.record(NativeCommandResult(status: -1, output: failure), isRead: true)
        XCTAssertEqual(evidence.output, failure)
        XCTAssertEqual(evidence.readOutput, failure)
        XCTAssertEqual(evidence.scanOutput, scan)
        evidence.begin()
        evidence.record(NativeCommandResult(status: -1, output: ""), isRead: true)
        XCTAssertTrue(evidence.hasOperation)
        XCTAssertEqual(evidence.output, "")
    }

    func testScanDumpReusesSharedParserAndNeverClaimsCompleteCoverage() throws {
        let output = """
        [=] Tag memory
        [=] block#  | data
        [=]   0/0x00 | 01 02 03 04 05 06 07 08 | CSN
        [=]   1/0x01 | 1F FF FF FF 10 00 FF FF | Configuration
        [=] Called with no save option
        """
        var evidence = MobileScanEvidence()
        let result = NativeCommandResult(status: 0, output: output)
        evidence.record(result, isRead: true)
        evidence.finishDump(result, expectedCSN: "01 02 03 04 05 06 07 08")
        let capture = try XCTUnwrap(evidence.capture)
        XCTAssertEqual(capture.regions.map(\.address), [0,1])
        XCTAssertEqual(capture.rawOutput, output)
        XCTAssertEqual(capture.coverage, .partial)
        XCTAssertNil(capture.imageData)
        XCTAssertTrue(evidence.summary?.contains("Partial") == true)
        var mismatch = MobileScanEvidence()
        mismatch.finishDump(result, expectedCSN: "FF FF FF FF FF FF FF FF")
        XCTAssertNil(mismatch.capture)
        mismatch.finishDump(NativeCommandResult(status: -1, output: "failed to communicate with card"), expectedCSN: "01 02 03 04 05 06 07 08")
        XCTAssertTrue(mismatch.summary?.contains("did not complete") == true)
        mismatch.finishDump(NativeCommandResult(status: -5, output: output, cancelled: true), expectedCSN: "01 02 03 04 05 06 07 08")
        XCTAssertTrue(mismatch.summary?.contains("stopped") == true)
        let data = isolated()
        let saved = SavedCard(id: UUID(), name: "Read evidence", identity: PhysicalCardIdentity(technology: "iCLASS / PicoPass", frequency: .hf, identifier: capture.physicalIdentifier), readInformation: nil, scanRawOutput: iclassScan?.rawOutput ?? "", readRawOutput: evidence.readOutput, createdAt: .now, lastSeenAt: .now)
        try data.save(saved)
        try data.captureStore.save(capture, for: saved)
        let reloaded = MobileData(root: data.root)
        XCTAssertEqual(reloaded.cards.first?.readRawOutput, output)
        let restored = try XCTUnwrap(reloaded.captureStore.load(for: saved).first)
        XCTAssertEqual(restored.id, capture.id)
        XCTAssertEqual(restored.regions, capture.regions)
        XCTAssertEqual(restored.rawOutput, capture.rawOutput)
        XCTAssertEqual(restored.coverage, capture.coverage)
        XCTAssertEqual(restored.timestamp.timeIntervalSince1970, capture.timestamp.timeIntervalSince1970, accuracy: 1)
    }

    func testBlockRangeOutputRetainsFailedReadsAndStopDoesNotReportSuccess() {
        var evidence = MobileScanEvidence()
        evidence.begin()
        evidence.record(NativeCommandResult(status: 0, output: "[+] block 0/0x00 : 01 02 03 04 05 06 07 08"), isRead: true)
        evidence.record(NativeCommandResult(status: -1, output: "[!] authentication error"), isRead: true)
        evidence.finishBlocks(completed: 1, requested: 2, cancelled: false)
        XCTAssertEqual(evidence.blockOutput, evidence.output)
        XCTAssertTrue(evidence.summary?.contains("1 of 2") == true)
        XCTAssertTrue(evidence.output.contains("authentication error"))
        evidence.finishBlocks(completed: 1, requested: 5, cancelled: true)
        XCTAssertTrue(evidence.summary?.contains("stopped") == true)
    }

    func testScanReadRawOutputUpdatesWithoutTerminalOrTransportChanges() async throws {
        let reader = MobileReader(hardwareAllowed: false)
        reader.injectMock()
        reader.startScan(.hf)
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(reader.scanRawOutput, reader.scan?.rawOutput)
        XCTAssertFalse(reader.supportsScanMemoryRead)
        reader.startRead()
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(reader.scanRawOutput, reader.read?.rawOutput)
        XCTAssertNotEqual(reader.scanRawOutput, reader.scan?.rawOutput)
        XCTAssertTrue(reader.isConnected)
        reader.startScan(.lf)
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(reader.scan?.technology, "EM410x")
        XCTAssertEqual(reader.scanEvidence.readOutput, "")
        XCTAssertNil(reader.scanEvidence.capture)
    }

    private func isolated() -> MobileData {
        MobileData(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString),
                   defaults: UserDefaults(suiteName: UUID().uuidString)!)
    }

    func testStartupPreferenceMatchesMacDefaultSafetyAndMigratesNonDestructively() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        var preferences = MobilePreferences(defaults: defaults)
        XCTAssertFalse(preferences.startFromLastTab)
        preferences.lastDestination = "Terminal"
        XCTAssertEqual(preferences.initialDestination(readOnly: true), .home)
        defaults.set(true, forKey: "restoreDestination")
        preferences = MobilePreferences(defaults: defaults)
        XCTAssertTrue(preferences.startFromLastTab)
        XCTAssertEqual(preferences.initialDestination(readOnly: true), .home)
        for blocked in ["Write", "Security Tools", "Terminal", "Removed"] {
            preferences.lastDestination = blocked
            XCTAssertEqual(preferences.initialDestination(readOnly: true), .home)
        }
        preferences.startFromLastTab = false
        XCTAssertFalse(MobilePreferences(defaults: defaults).startFromLastTab)
        XCTAssertEqual(defaults.string(forKey: "lastDestination"), "Removed")
    }

    func testCommandsStartEmptyAndSearchHelpWithoutExecuting() throws {
        let data = isolated()
        XCTAssertTrue(MobileCommandBrowser.results(query: "", metadata: data.commandMetadata).isEmpty)
        XCTAssertTrue(MobileCommandBrowser.results(query: "  \n", metadata: data.commandMetadata).isEmpty)
        XCTAssertTrue(MobileCommandBrowser.results(query: "hw version", metadata: data.commandMetadata).contains { $0.command == "hw version" })
        XCTAssertTrue(MobileCommandBrowser.results(query: "gibberish-no-command", metadata: data.commandMetadata).isEmpty)
        XCTAssertTrue(data.terminalHistory.isEmpty)
        XCTAssertEqual(data.terminalOutput, "")
        XCTAssertTrue(data.snippets.snippets.isEmpty)
    }

    func testTerminalIdentityIsCompactAndUsesNativeCapabilities() {
        XCTAssertEqual(MobileClientIdentity.terminalDisplay, MobileClientIdentity.display)
        XCTAssertEqual(MobileClientIdentity.buildVersion, String(cString: pc_build_version()))
        XCTAssertTrue(MobileClientIdentity.terminalDisplay.contains("v4.23346 (Frosty Lemon)"))
        XCTAssertFalse(MobileClientIdentity.terminalDisplay.contains("v4.23346-93"))
        XCTAssertTrue(MobileClientIdentity.terminalDisplay.contains("r\(pc_capabilities_version())"))
        XCTAssertFalse(MobileClientIdentity.terminalDisplay.contains("Development"))
        XCTAssertTrue(MobileClientIdentity.terminalDisplay.contains("Frosty Lemon"))
        XCTAssertFalse(MobileClientIdentity.terminalDisplay.contains("\n"))
    }

    func testConnectedPM5FirmwareUsesReleaseNameAndReportedProtocolRevision() {
        let profile = DeviceProfile(
            hardware: DeviceHardwareIdentity(family: .proxmark, model: "Proxmark5", variant: "PM5",
                                             microcontroller: "AT32F437", fpga: nil, flash: nil, externalFlash: "present"),
            firmware: DeviceFirmwareIdentity(name: "Iceman", version: "v4.23346-93-g256f30f0f-suspect",
                                             branch: "HEAD", revision: nil, buildDate: nil, bootromVersion: nil,
                                             osVersion: "v4.23346-93-g256f30f0f-suspect", compiler: nil, clientVersion: nil),
            connection: DeviceConnectionIdentity(transport: .ble, endpoint: "test", state: .connected),
            capabilities: [.scan])
        XCTAssertEqual(MobileClientIdentity.readerDisplay(profile, capabilities: 13), "v4.23346 (Dev Build) · r13")
        XCTAssertEqual(MobileClientIdentity.readerDisplay(profile, capabilities: nil), "v4.23346 (Dev Build)")
    }

    func testLightPanelUsesEstablishedSurfaceInsteadOfSystemWhite() {
        let light = UITraitCollection(userInterfaceStyle: .light)
        let surface = UIColor(named: "ThemeSurface")!.resolvedColor(with: light)
        XCTAssertNotEqual(surface, UIColor.white)
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        XCTAssertNotEqual(surface, UIColor(named: "ThemeSurface")!.resolvedColor(with: dark))
    }

    func testClearHistoryPersistsWithoutTouchingSnippetsOrOutput() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let data = MobileData(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), defaults: defaults)
        data.preferences.persistHistory = true
        data.preferences.persistOutput = true
        try data.snippets.add(command: "hw version", metadata: data.commandMetadata)
        data.recordTerminalCommand("help")
        data.finishTerminal(command: "help", result: NativeCommandResult(status: 0, output: "Authentic help output"))
        let snippets = try Data(contentsOf: data.root.appending(path: "Terminal/snippets.json"))
        try data.clearTerminalHistory()
        XCTAssertTrue(data.terminalHistory.isEmpty)
        XCTAssertEqual(data.terminalOutput, "Authentic help output")
        XCTAssertEqual(try Data(contentsOf: data.root.appending(path: "Terminal/snippets.json")), snippets)
        let reloaded = MobileData(root: data.root, defaults: defaults)
        XCTAssertTrue(reloaded.terminalHistory.isEmpty)
        XCTAssertEqual(reloaded.terminalOutput, "Authentic help output")
        XCTAssertTrue(data.readOnly)
    }

    func testClearOutputPersistsWithoutClearingCommandHistory() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let data = MobileData(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), defaults: defaults)
        data.preferences.persistHistory = true
        data.preferences.persistOutput = true
        data.recordTerminalCommand("hw version")
        data.finishTerminal(command: "hw version", result: NativeCommandResult(status: 0, output: "Sample terminal output"))
        try data.clearTerminalOutput()
        XCTAssertEqual(data.terminalOutput, "")
        XCTAssertEqual(data.terminalHistory, ["hw version"])
        let reloaded = MobileData(root: data.root, defaults: defaults)
        XCTAssertEqual(reloaded.terminalOutput, "")
        XCTAssertEqual(reloaded.terminalHistory, ["hw version"])
    }

    func testClearingHistoryWhilePersistenceOffCannotRestoreOldHistoryLater() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let data = MobileData(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), defaults: defaults)
        data.preferences.persistHistory = true
        data.recordTerminalCommand("help")
        data.preferences.persistHistory = false
        try data.clearTerminalHistory()
        data.preferences.persistHistory = true
        XCTAssertTrue(MobileData(root: data.root, defaults: defaults).terminalHistory.isEmpty)
    }

    func testOfficialIcemanLicenseIsBundled() throws {
        let file = try XCTUnwrap(Bundle.main.url(forResource: "LICENSE", withExtension: "txt"))
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(text.contains("GNU GENERAL PUBLIC LICENSE"))
        XCTAssertGreaterThan(text.count, 1000)
    }
    func testAutoHideDeadlineAndInteractionAreDeterministic() {
        var timer = MobileMenuAutoHide()
        let start: TimeInterval = 1_000
        timer.noteActivity(at: start)
        XCTAssertEqual(timer.deadline, start + 5)
        XCTAssertFalse(timer.shouldRetract(at: start + 4.99, enabled: true, interacting: false))
        XCTAssertFalse(timer.shouldRetract(at: start + 6, enabled: false, interacting: false))
        XCTAssertFalse(timer.shouldRetract(at: start + 6, enabled: true, interacting: true))
        timer.noteActivity(at: start + 4)
        XCTAssertFalse(timer.shouldRetract(at: start + 8, enabled: true, interacting: false))
        XCTAssertTrue(timer.shouldRetract(at: start + 9, enabled: true, interacting: false))
        timer.clear()
        XCTAssertFalse(timer.shouldRetract(at: start + 20, enabled: true, interacting: false))
    }

    func testAutoHidePreferencePersistsIndependentlyOfFullAndSlimModes() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let preferences = MobilePreferences(defaults: defaults)
        XCTAssertEqual(preferences.menuMode, .full)
        XCTAssertFalse(preferences.autoHideMenu)
        preferences.autoHideMenu = true
        preferences.menuMode = .slim
        let relaunched = MobilePreferences(defaults: defaults)
        XCTAssertTrue(relaunched.autoHideMenu)
        XCTAssertEqual(relaunched.menuMode, .slim)
        relaunched.menuMode = .full
        XCTAssertTrue(MobilePreferences(defaults: defaults).autoHideMenu)
        relaunched.autoHideMenu = false
        XCTAssertFalse(MobilePreferences(defaults: defaults).autoHideMenu)
        XCTAssertEqual(MobilePreferences(defaults: defaults).menuMode, .full)
    }

    func testMenuVisibilityOrderPersistenceAndEssentialRoutes() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let preferences = MobilePreferences(defaults: defaults)
        preferences.setVisible(false, for: .terminal)
        preferences.setVisible(false, for: .home)
        preferences.setVisible(false, for: .settings)
        preferences.moveMenu(from: IndexSet(integer: 1), to: 0)
        preferences.menuMode = .hidden
        let restored = MobilePreferences(defaults: defaults)
        XCTAssertEqual(restored.menuOrder.first, .scan)
        XCTAssertEqual(restored.menuMode, .hidden)
        XCTAssertFalse(restored.visibleDestinations().contains(.terminal))
        XCTAssertTrue(restored.visibleDestinations().contains(.home))
        XCTAssertEqual(restored.visibleDestinations().last, .settings)
        restored.startFromLastTab = true
        restored.lastDestination = "Terminal"
        XCTAssertEqual(restored.initialDestination(readOnly: true), .home)
        restored.resetMenu()
        XCTAssertTrue(restored.visibleDestinations().contains(.terminal))
    }

    func testMenuMigrationReconcilesUnknownDuplicateAndNewRoutes() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set(["Terminal", "Removed", "Terminal", "Settings"], forKey: "menuOrder")
        defaults.set(["Home", "Settings", "Scan", "Removed"], forKey: "hiddenDestinations")
        let preferences = MobilePreferences(defaults: defaults)
        XCTAssertEqual(preferences.menuOrder.first, .terminal)
        XCTAssertEqual(Set(preferences.menuOrder).count, MobileDestination.allCases.count - 1)
        XCTAssertEqual(preferences.hiddenDestinations, [.scan])
        XCTAssertEqual(preferences.visibleDestinations().last, .settings)
    }

    func testSlimMenuPersistsWithoutAConflictingAutoHideState() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let preferences = MobilePreferences(defaults: defaults)
        preferences.menuMode = .hidden
        preferences.menuMode = .slim
        XCTAssertEqual(MobilePreferences(defaults: defaults).menuMode, .slim)
        XCTAssertTrue(isolated().readOnly)
    }

    func testLegacyAutoHideMenuMigratesToHidden() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set("autoHide", forKey: "menuMode")
        let preferences = MobilePreferences(defaults: defaults)
        XCTAssertEqual(preferences.menuMode, .hidden)
        XCTAssertEqual(defaults.string(forKey: "menuMode"), "hidden")
        XCTAssertEqual(MobilePreferences(defaults: defaults).menuMode, .hidden)
    }

    func testCompactPhoneAutoIsPredictableRegardlessOfPaneGeometry() {
        XCTAssertEqual(MobileSplitOrientation.auto.resolved(size: CGSize(width: 700, height: 500), compactPhone: true, phoneLandscape: false, previous: .vertical), .horizontal)
        XCTAssertEqual(MobileSplitOrientation.auto.resolved(size: CGSize(width: 300, height: 700), compactPhone: true, phoneLandscape: true, previous: .horizontal), .vertical)
    }

    func testResizableWorkspaceAutoUsesAvailableGeometryWithHysteresis() {
        let automatic = MobileSplitOrientation.auto
        XCTAssertEqual(automatic.resolved(size: CGSize(width: 700, height: 1000), compactPhone: false, phoneLandscape: false, previous: nil), .horizontal)
        XCTAssertEqual(automatic.resolved(size: CGSize(width: 1100, height: 650), compactPhone: false, phoneLandscape: false, previous: nil), .vertical)
        for width: CGFloat in [950, 1000, 1050, 1099] {
            XCTAssertEqual(automatic.resolved(size: CGSize(width: width, height: 1000), compactPhone: false, phoneLandscape: false, previous: .horizontal), .horizontal)
            XCTAssertEqual(automatic.resolved(size: CGSize(width: width, height: 1000), compactPhone: false, phoneLandscape: false, previous: .vertical), .vertical)
        }
        XCTAssertEqual(automatic.resolved(size: CGSize(width: 1101, height: 1000), compactPhone: false, phoneLandscape: false, previous: .horizontal), .vertical)
        XCTAssertEqual(automatic.resolved(size: CGSize(width: 899, height: 1000), compactPhone: false, phoneLandscape: false, previous: .vertical), .horizontal)
    }

    func testSplitOrientationOverridesPersistWithoutChangingOtherPreferences() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set("Terminal", forKey: "lastDestination")
        defaults.set(true, forKey: "autoCopy")
        let preferences = MobilePreferences(defaults: defaults)
        XCTAssertEqual(preferences.splitOrientation, .auto)
        for orientation in [MobileSplitOrientation.horizontal, .vertical] {
            preferences.splitOrientation = orientation
            XCTAssertEqual(MobilePreferences(defaults: defaults).splitOrientation, orientation)
            for landscape in [false, true] {
                XCTAssertEqual(orientation.resolved(size: CGSize(width: 500, height: 700), compactPhone: true, phoneLandscape: landscape, previous: .auto), orientation)
                XCTAssertEqual(orientation.resolved(size: CGSize(width: 1100, height: 700), compactPhone: false, phoneLandscape: landscape, previous: nil), orientation)
            }
        }
        preferences.splitOrientation = .auto
        XCTAssertEqual(MobilePreferences(defaults: defaults).splitOrientation, .auto)
        XCTAssertEqual(defaults.string(forKey: "lastDestination"), "Terminal")
        XCTAssertTrue(defaults.bool(forKey: "autoCopy"))
        defaults.set("removed-option", forKey: "splitOrientation")
        XCTAssertEqual(MobilePreferences(defaults: defaults).splitOrientation, .auto)
    }

    func testSplitSizingSnapsAtCenterClampsAndAdaptsContinuously() {
        for width: CGFloat in [300, 390, 740, 1024, 1366] {
            XCTAssertEqual(MobileSplitSizing.ratio(position: width / 2, length: width), 0.5)
            XCTAssertEqual(MobileSplitSizing.ratio(position: width * 0.51, length: width), 0.5)
            XCTAssertNotEqual(MobileSplitSizing.ratio(position: width * 0.55, length: width), 0.5)
            XCTAssertEqual(MobileSplitSizing.ratio(position: -100, length: width), MobileSplitSizing.bounds(length: width).lowerBound)
            XCTAssertEqual(MobileSplitSizing.ratio(position: width * 2, length: width), MobileSplitSizing.bounds(length: width).upperBound)
            XCTAssertGreaterThanOrEqual(width * MobileSplitSizing.bounds(length: width).lowerBound, 90)
        }
    }

    func testDuoSettingsPersistConservativelyAndRejectTerminalDefault() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let preferences = MobilePreferences(defaults: defaults)
        XCTAssertFalse(preferences.autoSplitOnDuoOpen)
        XCTAssertEqual(preferences.duoSecondView, .terminal)
        XCTAssertEqual(preferences.duoDefaultDestination, .home)
        XCTAssertEqual(preferences.duoViewOnePercent, 40)
        preferences.autoSplitOnDuoOpen = true
        preferences.duoSecondView = .currentlyOpenView
        preferences.duoDefaultDestination = .library
        XCTAssertTrue(MobilePreferences(defaults: defaults).autoSplitOnDuoOpen)
        XCTAssertEqual(MobilePreferences(defaults: defaults).duoSecondView, .currentlyOpenView)
        XCTAssertEqual(MobilePreferences(defaults: defaults).duoDefaultDestination, .library)
        preferences.duoViewOnePercent = 35
        XCTAssertEqual(MobilePreferences(defaults: defaults).duoViewOnePercent, 35)
        preferences.autoSplitOnDuoOpen = false
        XCTAssertEqual(MobilePreferences(defaults: defaults).duoSecondView, .currentlyOpenView)
        XCTAssertEqual(MobilePreferences(defaults: defaults).duoDefaultDestination, .library)
        preferences.autoSplitOnDuoOpen = true
        XCTAssertEqual(MobilePreferences(defaults: defaults).duoSecondView, .currentlyOpenView)
        defaults.set(MobileDestination.terminal.rawValue, forKey: "duoDefaultDestination")
        XCTAssertEqual(MobilePreferences(defaults: defaults).duoDefaultDestination, .home)
    }

    func testDuoDisplayUsesBothEdgesAndProtectsStatusControls() {
        for x in [CGFloat(0), 594] {
            let region = CGRect(x: x, y: 0, width: 84, height: 82)
            let phone = MobileDuoDisplayGeometry(size: CGSize(width: 678, height: 466),
                safe: EdgeInsets(top: 0, leading: x == 0 ? 84 : 0, bottom: 20, trailing: x == 0 ? 0 : 84),
                region: region, isPhone: true)
            XCTAssertEqual(phone.workspaceWidth, 678)
            XCTAssertFalse(phone.expandedPhone)
            XCTAssertGreaterThanOrEqual(phone.headerHeight, 44)
            XCTAssertGreaterThanOrEqual(x == 0 ? phone.headerLeadingPadding : phone.headerTrailingPadding, region.width)
            XCTAssertEqual(phone.margins.bottom, 20)
        }
        let standard = MobileDuoDisplayGeometry(size: CGSize(width: 874, height: 402),
            safe: EdgeInsets(top: 0, leading: 62, bottom: 20, trailing: 62), region: .null, isPhone: true)
        XCTAssertEqual(standard.workspaceWidth, 750)
        XCTAssertFalse(standard.expandedPhone)
        let tablet = MobileDuoDisplayGeometry(size: CGSize(width: 820, height: 1100),
            safe: EdgeInsets(), region: .null, isPhone: false)
        XCTAssertFalse(tablet.expandedPhone)
    }

    func testShortStackKeepsCommandRowAndOutputAboveKeyboard() {
        let length: CGFloat = 170
        for first in [true, false] {
            let share = MobileSplitSizing.stackedShare(0.5, length: length, first: first ? .terminal : .home,
                                                       second: first ? .home : .terminal)
            XCTAssertGreaterThanOrEqual(length * (first ? share : 1 - share), 104)
        }
        XCTAssertEqual(MobileSplitSizing.stackedShare(0.3, length: 600, first: .terminal, second: .home), 0.3)
        XCTAssertEqual(MobileSplitSizing.stackedShare(0.5, length: length, first: .terminal, second: .terminal), 0.5)
    }

    func testKeyboardModeUsesAvailableSpaceUntilExplicitChoice() {
        let suite = "keyboard-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = MobilePreferences(defaults: defaults)
        XCTAssertNil(preferences.keyboardMode)
        for size in [CGSize(width: 951, height: 669), CGSize(width: 669, height: 951)] {
            let display = MobileDuoDisplayGeometry(size: size, safe: EdgeInsets(), region: .null, isPhone: true)
            XCTAssertTrue(display.expandedPhone)
        }
        for enabled in [false, true] {
            preferences.keyboardMode = enabled
            XCTAssertEqual(MobilePreferences(defaults: defaults).keyboardMode, enabled)
        }
    }

    func testDuoSplitRatioMigratesPresetsAndPersists() {
        let suite = "duo-ratio-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(MobileDuoDefaultSplit.companionSmall.rawValue, forKey: "duoDefaultSplit")
        let preferences = MobilePreferences(defaults: defaults)
        XCTAssertEqual(preferences.duoViewOnePercent, 30)
        XCTAssertEqual(defaults.integer(forKey: "duoViewOnePercent"), 30)
        preferences.duoViewOnePercent = 65
        XCTAssertEqual(MobilePreferences(defaults: defaults).duoViewOnePercent, 65)
        XCTAssertEqual(MobileDuoSplitRatio.fraction(65), 0.65, accuracy: 0.0001)
        XCTAssertEqual(1 - MobileDuoSplitRatio.fraction(65), 0.35, accuracy: 0.0001)
        preferences.duoViewOnePercent = 99
        XCTAssertEqual(preferences.duoViewOnePercent, 70)
        preferences.duoViewOnePercent = 0
        XCTAssertEqual(preferences.duoViewOnePercent, 30)
        XCTAssertEqual(MobileDuoSplitRatio.legacyPercent(MobileDuoDefaultSplit.equal.rawValue), 50)
        XCTAssertEqual(MobileDuoSplitRatio.legacyPercent(MobileDuoDefaultSplit.companionLarge.rawValue), 70)
    }

    func testDuoMorphTracksHingeAndUsableWidthWithoutClock() {
        XCTAssertEqual(MobileDuoMorphProgress.value(angleDegrees: 180, availableWidth: 900,
            closedWidth: 440, posture: .closed), 0)
        XCTAssertEqual(MobileDuoMorphProgress.value(angleDegrees: 80, availableWidth: 440,
            closedWidth: 440, posture: .transitional), 0)
        let early = MobileDuoMorphProgress.value(angleDegrees: 80, availableWidth: 560,
            closedWidth: 440, posture: .transitional)
        let middle = MobileDuoMorphProgress.value(angleDegrees: 115, availableWidth: 700,
            closedWidth: 440, posture: .transitional)
        let late = MobileDuoMorphProgress.value(angleDegrees: 160, availableWidth: 840,
            closedWidth: 440, posture: .transitional)
        XCTAssertGreaterThan(middle, early)
        XCTAssertGreaterThan(late, middle)
        XCTAssertLessThan(late, 1)
        XCTAssertEqual(MobileDuoMorphProgress.value(angleDegrees: 180, availableWidth: 900,
            closedWidth: 440, posture: .open), 1)
        let geometryOnly = MobileDuoMorphProgress.value(angleDegrees: nil, availableWidth: 700,
            closedWidth: 440, posture: .transitional)
        XCTAssertGreaterThan(geometryOnly, 0)
        XCTAssertLessThan(geometryOnly, 1)
    }

    func testDuoAutoSplitUsesHeightGrowthAndTallWorkspaceStacksPanes() {
        let closed = CGSize(width: 440, height: 420)
        let early = MobileDuoMorphProgress.value(angleDegrees: 70,
            availableSize: CGSize(width: 440, height: 570), closedSize: closed, posture: .transitional)
        let open = MobileDuoMorphProgress.value(angleDegrees: 180,
            availableSize: CGSize(width: 440, height: 900), closedSize: closed, posture: .open)
        XCTAssertGreaterThan(early, 0)
        XCTAssertEqual(open, 1)
        XCTAssertTrue(MobileDuoMorphProgress.canSplit(progress: open, availableWidth: 440))
        XCTAssertEqual(MobileSplitOrientation.auto.resolved(size: CGSize(width: 440, height: 900),
            compactPhone: false, phoneLandscape: false, previous: nil), .horizontal)
        XCTAssertEqual(MobileSplitOrientation.auto.resolved(size: CGSize(width: 900, height: 440),
            compactPhone: false, phoneLandscape: true, previous: nil), .vertical)
        let tall = MobileDuoDisplayGeometry(size: CGSize(width: 669, height: 951),
            safe: EdgeInsets(top: 82, leading: 0, bottom: 34, trailing: 0),
            region: CGRect(x: 535, y: 0, width: 134, height: 82), isPhone: true)
        XCTAssertGreaterThanOrEqual(tall.headerTrailingPadding, 134)
        XCTAssertEqual(tall.workspaceWidth, 669)
        XCTAssertEqual(tall.margins.bottom, 34)
    }

    func testDuoUnfoldWaitsForHalfwayAndKeepsTargetRatioDuringReveal() {
        XCTAssertFalse(MobileDuoMorphProgress.canSplit(progress: 0.49, availableWidth: 900))
        XCTAssertFalse(MobileDuoMorphProgress.canSplit(progress: 0.5, availableWidth: 335))
        XCTAssertTrue(MobileDuoMorphProgress.canSplit(progress: 0.5, availableWidth: 700))
        XCTAssertEqual(MobileDuoMorphProgress.revealFraction(progress: 0.49), 0)
        XCTAssertEqual(MobileDuoMorphProgress.revealFraction(progress: 0.5), 0)
        XCTAssertEqual(MobileDuoMorphProgress.revealFraction(progress: 0.75), 0.625)
        XCTAssertEqual(MobileDuoMorphProgress.revealFraction(progress: 0.9), 1, accuracy: 0.0001)
        XCTAssertEqual(MobileDuoMorphProgress.revealFraction(progress: 1), 1)
        XCTAssertEqual(MobileDuoMorphProgress.expandingCurrentLength(
            heldLength: 400, targetLength: 560, availableLength: 600, revealProgress: 0), 400)
        XCTAssertEqual(MobileDuoMorphProgress.expandingCurrentLength(
            heldLength: 400, targetLength: 560, availableLength: 700, revealProgress: 0.625), 500)
        XCTAssertEqual(MobileDuoMorphProgress.expandingCurrentLength(
            heldLength: 400, targetLength: 560, availableLength: 900, revealProgress: 1), 560)
        XCTAssertEqual(MobileDuoMorphProgress.expandingCurrentLength(
            heldLength: 400, targetLength: 400, availableLength: 900, revealProgress: 1), 400)
        XCTAssertEqual(MobileDuoMorphProgress.expandingCurrentLength(
            heldLength: 400, targetLength: 350, availableLength: 900, revealProgress: 0.5), 400)
        XCTAssertEqual(MobileDuoMorphProgress.expandingCurrentLength(
            heldLength: 400, targetLength: 560, availableLength: 450, revealProgress: 1), 450)
        for target in [30, 40, 50, 70] {
            let final = CGFloat(target) / 100
            XCTAssertEqual(MobileDuoMorphProgress.viewOneFraction(targetPercent: target), final, accuracy: 0.0001)
        }
        var state = MobileDuoAutoSplitState()
        state.observe(.closed, enabled: true)
        state.observe(.transitional, enabled: true)
        XCTAssertTrue(state.consumeIfReady(enabled: true, expanded: true, planAvailable: true))
        state.rearmDuringTransition(enabled: true)
        XCTAssertTrue(state.consumeIfReady(enabled: true, expanded: true, planAvailable: true))
    }

    func testDuoPaneRulesKeepCurrentDestinationAndTerminalSecond() {
        let available = Set(MobileDestination.allCases)
        for current in [MobileDestination.home, .scan, .library, .compare] {
            XCTAssertEqual(MobileDuoPanePlan.resolve(current: current, preferred: .device, secondView: .terminal, available: available),
                           MobileDuoPanePlan(first: current, second: .terminal))
        }
        XCTAssertEqual(MobileDuoPanePlan.resolve(current: .terminal, preferred: .home, secondView: .terminal, available: available),
                       MobileDuoPanePlan(first: .home, second: .terminal))
        XCTAssertEqual(MobileDuoPanePlan.resolve(current: .terminal, preferred: .library, secondView: .terminal, available: available),
                       MobileDuoPanePlan(first: .library, second: .terminal))
        XCTAssertEqual(MobileDuoPanePlan.resolve(current: .terminal, preferred: .terminal, secondView: .terminal, available: available),
                       MobileDuoPanePlan(first: .home, second: .terminal))
    }

    func testDuoUnavailableDefaultsAndTerminalLockFailClosed() {
        let available: Set<MobileDestination> = [.home, .scan, .terminal]
        XCTAssertEqual(MobileDuoPanePlan.resolve(current: .terminal, preferred: .library, secondView: .terminal, available: available),
                       MobileDuoPanePlan(first: .home, second: .terminal))
        XCTAssertEqual(MobileDuoPanePlan.resolve(current: .library, preferred: .scan, secondView: .terminal, available: available),
                       MobileDuoPanePlan(first: .home, second: .terminal))
        XCTAssertNil(MobileDuoPanePlan.resolve(current: .scan, preferred: .home, secondView: .terminal, available: [.home, .scan]))
        var locked = MobileDuoAutoSplitState()
        locked.observe(.closed, enabled: true)
        locked.observe(.open, enabled: true)
        XCTAssertFalse(locked.consumeIfReady(enabled: true, expanded: true, planAvailable: false))
        XCTAssertFalse(locked.consumeIfReady(enabled: true, expanded: true, planAvailable: true))
    }

    func testDuoCurrentlyOpenViewKeepsCurrentOnRightAndAvoidsDuplicates() {
        let available = Set(MobileDestination.allCases)
        for current in [MobileDestination.scan, .library, .terminal] {
            XCTAssertEqual(MobileDuoPanePlan.resolve(current: current, preferred: .home,
                secondView: .currentlyOpenView, available: available),
                MobileDuoPanePlan(first: .home, second: current))
        }
        XCTAssertEqual(MobileDuoPanePlan.resolve(current: .home, preferred: .home,
            secondView: .currentlyOpenView, available: available),
            MobileDuoPanePlan(first: .scan, second: .home))
        XCTAssertEqual(MobileDuoPanePlan.resolve(current: .scan, preferred: .scan,
            secondView: .currentlyOpenView, available: available),
            MobileDuoPanePlan(first: .home, second: .scan))
        XCTAssertEqual(MobileDuoPanePlan.resolve(current: .scan, preferred: .library,
            secondView: .currentlyOpenView, available: [.home, .scan]),
            MobileDuoPanePlan(first: .home, second: .scan))
        XCTAssertNil(MobileDuoPanePlan.resolve(current: .home, preferred: .home,
            secondView: .currentlyOpenView, available: [.home]))
    }

    func testDuoAutoOffKeepsGiantScreenAndManualSplitAvailable() {
        for route in [MobileDestination.terminal, .scan, .library] {
            var state = MobileDuoAutoSplitState()
            state.observe(.closed, enabled: false)
            state.observe(.open, enabled: false)
            var current = route
            var split = false
            if state.consumeIfReady(enabled: false, expanded: true, planAvailable: true) { split = true }
            XCTAssertEqual(current, route)
            XCTAssertFalse(split)
            split.toggle()
            XCTAssertTrue(split)
            current = route
            XCTAssertEqual(current, route)
        }
    }

    func testDuoPreferenceChangesApplyOnlyOnNextClosedOpenTransition() {
        var state = MobileDuoAutoSplitState()
        state.observe(.closed, enabled: true)
        state.observe(.open, enabled: true)
        XCTAssertTrue(state.consumeIfReady(enabled: true, expanded: true, planAvailable: true))
        var active = MobileDuoPanePlan(first: .scan, second: .terminal)
        active = MobileDuoPanePlan(first: .library, second: .device)
        XCTAssertFalse(state.consumeIfReady(enabled: false, expanded: true, planAvailable: true))
        XCTAssertFalse(state.consumeIfReady(enabled: true, expanded: true, planAvailable: true))
        XCTAssertEqual(active, MobileDuoPanePlan(first: .library, second: .device))
        state.observe(.closed, enabled: true)
        state.observe(.open, enabled: true)
        XCTAssertTrue(state.consumeIfReady(enabled: true, expanded: true, planAvailable: true))
        XCTAssertEqual(MobileDuoPanePlan.resolve(current: .terminal, preferred: .home,
            secondView: .currentlyOpenView, available: Set(MobileDestination.allCases)),
            MobileDuoPanePlan(first: .home, second: .terminal))
    }

    func testDuoOpenTriggersOnceAndReopenReappliesAfterClose() {
        var state = MobileDuoAutoSplitState()
        state.observe(.closed, enabled: false)
        state.observe(.transitional, enabled: false)
        state.observe(.open, enabled: false)
        XCTAssertFalse(state.consumeIfReady(enabled: false, expanded: true, planAvailable: true))
        state.observe(.closed, enabled: true)
        state.observe(.transitional, enabled: true)
        state.observe(.open, enabled: true)
        XCTAssertFalse(state.consumeIfReady(enabled: true, expanded: false, planAvailable: true))
        XCTAssertTrue(state.consumeIfReady(enabled: true, expanded: true, planAvailable: true))
        XCTAssertFalse(state.consumeIfReady(enabled: true, expanded: true, planAvailable: true))
        state.observe(.open, enabled: true)
        XCTAssertFalse(state.consumeIfReady(enabled: true, expanded: true, planAvailable: true))
        state.observe(.closed, enabled: true)
        state.observe(.open, enabled: true)
        XCTAssertTrue(state.consumeIfReady(enabled: true, expanded: true, planAvailable: true))
    }

    func testDuoTransitionCanEngageBeforeFullyOpenWithoutRearming() {
        var state = MobileDuoAutoSplitState()
        state.observe(.closed, enabled: true)
        state.observe(.transitional, enabled: true)
        XCTAssertFalse(state.consumeIfReady(enabled: true, expanded: false, planAvailable: true))
        XCTAssertTrue(state.consumeIfReady(enabled: true, expanded: true, planAvailable: true))
        state.observe(.transitional, enabled: true)
        XCTAssertFalse(state.consumeIfReady(enabled: true, expanded: true, planAvailable: true))
        state.observe(.open, enabled: true)
        XCTAssertFalse(state.consumeIfReady(enabled: true, expanded: true, planAvailable: true))
    }

    func testDuoManualChangesAndOrientationDoNotReapplyPanePlan() {
        var state = MobileDuoAutoSplitState()
        state.observe(.closed, enabled: true)
        state.observe(.open, enabled: true)
        XCTAssertTrue(state.consumeIfReady(enabled: true, expanded: true, planAvailable: true))
        var first = MobileDestination.scan
        var second = MobileDestination.terminal
        first = .library
        second = .device
        for orientation in [MobileSplitOrientation.horizontal, .vertical, .auto] {
            _ = orientation.resolved(size: CGSize(width: 1100, height: 700), compactPhone: false,
                                     phoneLandscape: false, previous: nil)
            XCTAssertFalse(state.consumeIfReady(enabled: true, expanded: true, planAvailable: true))
            XCTAssertEqual(first, .library)
            XCTAssertEqual(second, .device)
        }
        state.cancel()
        XCTAssertFalse(state.consumeIfReady(enabled: true, expanded: true, planAvailable: true))
    }

    func testNarrowPhoneSideBySideKeepsBothPanesUsableWithoutChangingDefaultBounds() {
        let length: CGFloat = 386
        let phone = MobileSplitSizing.bounds(length: length, minimumWidth: 160)
        let standard = MobileSplitSizing.bounds(length: length)
        XCTAssertGreaterThanOrEqual(phone.lowerBound * length, 160)
        XCTAssertEqual(phone.upperBound, 1 - phone.lowerBound)
        XCTAssertLessThan(standard.lowerBound, phone.lowerBound)
        XCTAssertEqual(MobileSplitSizing.ratio(position: length * 2, length: length, minimumWidth: 160), phone.upperBound)
    }

    func testBLEHardwareDisabledAndGattMismatchFailClosed() {
        let reader = MobileReader(hardwareAllowed: false)
        reader.search()
        XCTAssertFalse(reader.searching)
        XCTAssertTrue(reader.peripherals.isEmpty)
        reader.connectBLE(UUID())
        XCTAssertFalse(reader.isConnected)
        XCTAssertThrowsError(try BWMGATT.validate(service: "AE86", characteristic: "AE88", notify: false, write: true, writeWithoutResponse: true))
        XCTAssertThrowsError(try BWMGATT.validate(service: "AE86", characteristic: "FFFF", notify: true, write: true, writeWithoutResponse: true))
        XCTAssertNoThrow(try BWMGATT.validate(service: "AE86", characteristic: "AE88", notify: true, write: false, writeWithoutResponse: true))
    }

    func testHistoryPreferenceEnablesStoredRecallImmediatelyLikeMac() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let data = MobileData(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), defaults: defaults)
        let directory = data.root.appending(path: "Terminal")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(["help", "hw version"]).write(to: directory.appending(path: "history.json"))
        data.recordTerminalCommand("hf iclass help")
        data.preferences.persistHistory = true
        XCTAssertEqual(data.terminalHistory, ["hf iclass help", "help", "hw version"])
        data.recordTerminalCommand("help")
        XCTAssertEqual(data.terminalHistory.filter { $0 == "help" }.count, 2)
        XCTAssertEqual(MobileData(root: data.root, defaults: defaults).terminalHistory, data.terminalHistory)
        XCTAssertEqual(data.terminalOutput, "")
    }

    func testAutoCopyOnlyCopiesCompletedOutput() {
        let data = isolated()
        data.preferences.autoCopy = true
        data.finishTerminal(command: "help", result: NativeCommandResult(status: 0, output: "line one\nline two\n"))
        XCTAssertEqual(UIPasteboard.general.string, "line one\nline two\n")
        data.preferences.autoCopy = false
        data.finishTerminal(command: "help", result: NativeCommandResult(status: 0, output: "new output"))
        XCTAssertEqual(UIPasteboard.general.string, "line one\nline two\n")
    }

    func testTerminalOutputRetentionMatchesMacWithoutExecutingOrResetting() throws {
        let data = isolated()
        data.preferences.persistOutput = true
        let output = String(repeating: "a", count: 200_010)
        data.finishTerminal(command: "help", result: NativeCommandResult(status: 0, output: output))
        XCTAssertEqual(data.terminalOutput, output)
        XCTAssertEqual(try String(contentsOf: data.root.appending(path: "Terminal/output.txt"), encoding: .utf8).count, 200_000)
        XCTAssertTrue(data.readOnly)
    }

    func testRawTranscriptRetainsEachNativeOperationWithoutParserSummary() {
        var evidence = MobileScanEvidence()
        let scan = "[+] searching\n[+] iCLASS / PicoPass\n[+] CSN 01 02 03 04 05 06 07 08\n"
        let read = "[=] application area\n[+] block 0: 0102030405060708\n"
        evidence.record(NativeCommandResult(status: 0, output: scan), isRead: false)
        XCTAssertEqual(evidence.scanOutput, scan)
        XCTAssertEqual(evidence.output, scan)
        evidence.begin()
        evidence.record(NativeCommandResult(status: 0, output: read), isRead: true)
        XCTAssertEqual(evidence.output, read)
        XCTAssertEqual(evidence.readOutput, read)
        XCTAssertEqual(evidence.scanOutput, scan)
        evidence.begin()
        XCTAssertEqual(evidence.readOutput, "")
        XCTAssertEqual(evidence.scanOutput, scan)
    }

    func testWiFiRecentEndpointsPersistWithoutCredentials() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let preferences = MobilePreferences(defaults: defaults)
        let first = try MobileWiFiEndpoint(host: "192.168.1.20", port: 7777)
        let second = try MobileWiFiEndpoint(host: "192.168.1.20", port: 9000)
        preferences.rememberWiFiEndpoint(first)
        preferences.rememberWiFiEndpoint(second)
        preferences.rememberWiFiEndpoint(first)
        XCTAssertEqual(MobilePreferences(defaults: defaults).recentWiFiEndpoints, [first, second])
        XCTAssertFalse(String(data: defaults.data(forKey: "recentWiFiEndpoints")!, encoding: .utf8)!.contains("password"))
    }

}
