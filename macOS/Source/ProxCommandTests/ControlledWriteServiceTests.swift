import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct ControlledWriteServiceTests {
    private func draft(identifier: String = "E01500D0 E2B9DB3C") -> ControlledWriteDraft {
        ControlledWriteDraft(cardID: UUID(),
                             target: PhysicalCardIdentity(technology: "T5577", frequency: .lf,
                                                          identifier: identifier),
                             protocolKind: .t5577DataBlock1,
                             changeSummary: "Write a diagnostic data marker",
                             expectedBeforeFingerprint: String(repeating: "a", count: 64),
                             expectedAfterFingerprint: String(repeating: "b", count: 64),
                             intendedWord: 0x6EA70797)
    }

    private func profile() throws -> DeviceProfile {
        let url = try #require(Bundle(for: ControlledWriteFixtureBundle.self)
            .url(forResource: "pm5-hw-version-live", withExtension: "txt"))
        let output = try String(contentsOf: url, encoding: .utf8)
        return try #require(DeviceProfileParser.parse(output,
            endpoint: ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem-test")))
    }

    private func profile(_ fixtureName: String, family: PhysicalDeviceFamily) throws -> DeviceProfile {
        let url = try #require(Bundle(for: ControlledWriteFixtureBundle.self)
            .url(forResource: fixtureName, withExtension: "txt"))
        let output = try String(contentsOf: url, encoding: .utf8)
        return try #require(DeviceProfileParser.parse(output,
            endpoint: ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem-test"),
            expectedFamily: family))
    }

    private func service(executor: any CardWriteExecutor, readOnly: ReadOnlyFlag,
                         device: DeviceFlag, root: URL) -> ControlledWriteService {
        ControlledWriteService(executor: executor,
                               evidenceStore: ControlledWriteEvidenceStore(rootURL: root),
                               isReadOnly: { readOnly.value }, connectedDevice: { device.profile })
    }

    @Test func readOnlyDefaultsOnAndToggleOffNeverWritesByItself() async throws {
        let connection = ConnectionModel(transport: WriteTestTransport(), clientURL: nil,
                                         automaticallyConnect: false)
        #expect(connection.readOnlyMode)
        let executor = FakeCardWriteExecutor(target: draft().target)
        let flag = ReadOnlyFlag()
        let device = DeviceFlag(profile: try profile())
        let coordinator = service(executor: executor, readOnly: flag, device: device,
                                  root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        await coordinator.prepare(draft())
        #expect(coordinator.phase == .failed)
        #expect(executor.writeCount == 0)
        flag.value = false
        #expect(executor.writeCount == 0)
        #expect(!coordinator.canOffer(draft(identifier: "00")))
    }

    @Test func backupReviewCancelAndExplicitConfirmationGateTheWrite() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "Write-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let request = draft()
        let executor = FakeCardWriteExecutor(target: request.target)
        let flag = ReadOnlyFlag(value: false)
        let coordinator = service(executor: executor, readOnly: flag,
                                  device: DeviceFlag(profile: try profile()), root: root)
        await coordinator.prepare(request)
        #expect(coordinator.phase == .ready)
        #expect(executor.writeCount == 0)
        #expect(coordinator.review?.backup.completeForPlannedChange == true)
        coordinator.cancel()
        #expect(coordinator.phase == .cancelled)
        #expect(executor.writeCount == 0)
        await coordinator.prepare(request)
        flag.value = true
        await coordinator.confirmWrite()
        #expect(coordinator.phase == .failed)
        #expect(executor.writeCount == 0)
        flag.value = false
        await coordinator.prepare(request)
        await coordinator.confirmWrite()
        #expect(executor.writeCount == 1)
        #expect(coordinator.phase == .verified)
        let record = try #require(coordinator.record)
        #expect(record.verified)
        #expect(try ControlledWriteEvidenceStore(rootURL: root).verifyBackup(for: record))
        let evidence = root.appending(path: request.cardID.uuidString + "/write-evidence/" + record.id.uuidString)
        #expect(FileManager.default.fileExists(atPath: evidence.appending(path: "before-output.txt").path))
        #expect(FileManager.default.fileExists(atPath: evidence.appending(path: "after-output.txt").path))
    }

    @Test func unsupportedTargetsPrerequisitesAndIncompleteBackupFailBeforeWrite() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "Write-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let request = draft()
        let flag = ReadOnlyFlag(value: false)
        let device = DeviceFlag(profile: try profile())
        let unavailable = service(executor: UnavailableCardWriteExecutor(), readOnly: flag,
                                  device: device, root: root)
        await unavailable.prepare(request)
        #expect(unavailable.phase == .failed)
        #expect(!unavailable.canOffer(request))
        let incompatible = draft(identifier: "00")
        let fake = FakeCardWriteExecutor(target: request.target)
        let coordinator = service(executor: fake, readOnly: flag, device: device, root: root)
        await coordinator.prepare(incompatible)
        #expect(coordinator.phase == .failed)
        #expect(fake.writeCount == 0)
        fake.backupComplete = false
        await coordinator.prepare(request)
        #expect(coordinator.phase == .failed)
        #expect(fake.writeCount == 0)
        device.profile = nil
        await coordinator.prepare(request)
        #expect(coordinator.phase == .failed)
        #expect(fake.writeCount == 0)
    }

    @Test func mismatchAndTransportFailureNeverReportSuccess() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "Write-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let request = draft()
        let fake = FakeCardWriteExecutor(target: request.target)
        let coordinator = service(executor: fake, readOnly: ReadOnlyFlag(value: false),
                                  device: DeviceFlag(profile: try profile()), root: root)
        fake.failInspection = true
        await coordinator.prepare(request)
        #expect(coordinator.phase == .failed)
        #expect(fake.writeCount == 0)
        fake.failInspection = false
        await coordinator.prepare(request)
        fake.changedTargetOnSecondInspection = true
        await coordinator.confirmWrite()
        #expect(coordinator.phase == .failed)
        #expect(fake.writeCount == 0)
        fake.changedTargetOnSecondInspection = false
        await coordinator.prepare(request)
        fake.failWrite = true
        await coordinator.confirmWrite()
        #expect(coordinator.phase == .failed)
        #expect(coordinator.record?.verified == false)
        fake.failWrite = false
        await coordinator.prepare(request)
        fake.verificationFingerprint = "unexpected"
        await coordinator.confirmWrite()
        #expect(coordinator.phase == .failed)
        #expect(coordinator.record?.verified == false)
        fake.verificationFingerprint = String(repeating: "b", count: 64)
    }

    @Test func tamperedBackupOrDisconnectedDeviceBlocksConfirmation() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "Write-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let request = draft()
        let fake = FakeCardWriteExecutor(target: request.target)
        let device = DeviceFlag(profile: try profile())
        let coordinator = service(executor: fake, readOnly: ReadOnlyFlag(value: false),
                                  device: device, root: root)
        await coordinator.prepare(request)
        let evidenceID = try #require(coordinator.review?.evidenceID)
        let backup = root.appending(path: request.cardID.uuidString + "/write-evidence/" + evidenceID.uuidString + "/backup.bin")
        try Data([9, 9, 9]).write(to: backup)
        await coordinator.confirmWrite()
        #expect(coordinator.phase == .failed)
        #expect(fake.writeCount == 0)
        await coordinator.prepare(request)
        device.profile = nil
        await coordinator.confirmWrite()
        #expect(coordinator.phase == .failed)
        #expect(fake.writeCount == 0)
    }

    @Test func terminalAndFirmwareRemainSeparateFromWritePermission() {
        for input in ["hf iclass wrbl --blk 6", "lf em 410x clone --id 0102030405", "hw flash"] {
            #expect(throws: TerminalCommandError.self) { try TerminalCommandPolicy.validate(input) }
        }
        let firmware = FirmwareUpdateController()
        let initialPhase = firmware.workflow.phase
        let readOnly = ReadOnlyFlag(value: false)
        readOnly.value = true
        #expect(firmware.workflow.phase == initialPhase)
        #expect(firmware.canStart)
    }

    @Test func iClassWriteIsDeniedEvenWithAnExecutor() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let forbidden = ControlledWriteDraft(cardID: UUID(),
            target: PhysicalCardIdentity(technology: "iCLASS / PicoPass", frequency: .hf,
                                         identifier: "70 CF 52 1A FE FF 12 E0"),
            protocolKind: .iclassApplicationBlock, changeSummary: "Edit application block",
            expectedBeforeFingerprint: "before", expectedAfterFingerprint: "after")
        let fake = FakeCardWriteExecutor(target: forbidden.target)
        let coordinator = service(executor: fake, readOnly: ReadOnlyFlag(value: false),
                                  device: DeviceFlag(profile: try profile()), root: root)
        #expect(!coordinator.canOffer(forbidden))
        await coordinator.prepare(forbidden)
        #expect(coordinator.phase == .failed)
        #expect(fake.writeCount == 0)
    }

    @Test func compatibleReadersUseTheSameGuardedT5577Pipeline() throws {
        let profiles = try [profile(),
            profile("pm3-512-v4.23346-source-derived", family: .proxmark3),
            profile("icopy-x-flash-hw-version-live", family: .iCopyX)]
        let request = draft()
        for profile in profiles {
            let fake = FakeCardWriteExecutor(target: request.target)
            let flag = ReadOnlyFlag()
            let coordinator = service(executor: fake, readOnly: flag,
                device: DeviceFlag(profile: profile),
                root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
            #expect(!coordinator.canOffer(request))
            flag.value = false
            #expect(coordinator.canOffer(request))
            #expect(fake.writeCount == 0)
        }
    }
}

private final class ControlledWriteFixtureBundle: NSObject {}

@MainActor
private final class ReadOnlyFlag {
    var value: Bool
    init(value: Bool = true) { self.value = value }
}

@MainActor
private final class DeviceFlag {
    var profile: DeviceProfile?
    init(profile: DeviceProfile?) { self.profile = profile }
}

@MainActor
private final class FakeCardWriteExecutor: CardWriteExecutor {
    let target: PhysicalCardIdentity
    var backupComplete = true
    var failInspection = false
    var failWrite = false
    var changedTargetOnSecondInspection = false
    var verificationFingerprint = String(repeating: "b", count: 64)
    var writeCount = 0
    private var inspectCount = 0

    init(target: PhysicalCardIdentity) { self.target = target }
    func supports(_ draft: ControlledWriteDraft) -> Bool { draft.protocolKind == .t5577DataBlock1 || draft.protocolKind == .iclassApplicationBlock }
    func inspectTarget() async throws -> WriteTargetEvidence {
        if failInspection { throw CocoaError(.fileReadUnknown) }
        inspectCount += 1
        let identity = changedTargetOnSecondInspection && inspectCount.isMultiple(of: 2)
            ? PhysicalCardIdentity(technology: "T5577", frequency: .lf,
                                   identifier: "00000000 00000001") : target
        return WriteTargetEvidence(identity: identity, fingerprint: String(repeating: "a", count: 64),
                                   rawOutput: "before output")
    }
    func createBackup(for draft: ControlledWriteDraft) async throws -> WriteBackupEvidence {
        WriteBackupEvidence(data: Data(repeating: 1, count: 48), completeForPlannedChange: backupComplete,
                            rawOutput: "backup output")
    }
    func performWrite(_ draft: ControlledWriteDraft) async throws -> WriteReceipt {
        writeCount += 1
        if failWrite { throw CocoaError(.fileWriteUnknown) }
        return WriteReceipt(rawOutput: "write output")
    }
    func verifyTarget() async throws -> WriteTargetEvidence {
        WriteTargetEvidence(identity: target, fingerprint: verificationFingerprint, rawOutput: "after output")
    }
}

@MainActor
private final class WriteTestTransport: DeviceTransport {
    var onOutput: ((Data) -> Void)?
    var onExit: ((Int32) -> Void)?
    var onCommandCompleted: (() -> Void)?
    var onFailure: ((String) -> Void)?
    func availableEndpoints() -> [ConnectionEndpoint] { [] }
    func connect(executable: URL, endpoint: ConnectionEndpoint) throws { }
    func send(_ command: DeviceCommand) throws { }
    func disconnect() { }
}
