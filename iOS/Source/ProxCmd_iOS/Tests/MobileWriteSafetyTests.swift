import XCTest
@testable import ProxCmd_Community

@MainActor final class MobileWriteSafetyTests: XCTestCase {
    private func request() -> ControlledWriteDraft {
        ControlledWriteDraft(cardID: UUID(), target: PhysicalCardIdentity(technology: "T5577", frequency: .lf, identifier: "E01500D0 E2B9DB3C"), protocolKind: .t5577DataBlock1, changeSummary: "Mock diagnostic marker", expectedBeforeFingerprint: String(repeating: "a", count: 64), expectedAfterFingerprint: String(repeating: "b", count: 64), intendedWord: 1)
    }
    private func profile(_ transport: ConnectionTransport = .usb) -> DeviceProfile {
        DeviceProfile(hardware: DeviceHardwareIdentity(family: .proxmark, model: "Proxmark5", variant: "PM5", microcontroller: "AT32F437", fpga: nil, flash: "1024 KB", externalFlash: "present"), firmware: DeviceFirmwareIdentity(name: "Iceman", version: "v4.23346", branch: "release", revision: nil, buildDate: nil, bootromVersion: nil, osVersion: "", compiler: nil, clientVersion: "Iceman/release/v4.23346"), connection: DeviceConnectionIdentity(transport: transport, endpoint: "mock-only", state: .connected), capabilities: [.cardInformation])
    }
    private func coordinator(_ executor: MobileMockWrite, readOnly: @escaping () -> Bool = { false }, transport: ConnectionTransport = .usb) -> ControlledWriteService {
        let profile = profile(transport)
        return ControlledWriteService(executor: executor, evidenceStore: ControlledWriteEvidenceStore(rootURL: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)), isReadOnly: readOnly, connectedDevice: { profile })
    }
    func testReadOnlyBlocksBeforeBackupAndWrite() async {
        let executor = MobileMockWrite(target: request().target)
        let service = coordinator(executor, readOnly: { true })
        await service.prepare(request())
        XCTAssertEqual(service.phase, .failed)
        XCTAssertEqual(executor.writes, 0)
        XCTAssertEqual(executor.backups, 0)
    }
    func testUnvalidatedWirelessWriteFailsClosed() async {
        let executor = MobileMockWrite(target: request().target)
        let service = coordinator(executor, transport: .ble)
        await service.prepare(request())
        XCTAssertEqual(service.phase, .failed)
        XCTAssertEqual(executor.writes, 0)
    }
    func testBackupAndConfirmationAreSeparateAndCancelNeverWrites() async {
        let draft = request(); let executor = MobileMockWrite(target: draft.target)
        let service = coordinator(executor)
        await service.prepare(draft)
        XCTAssertEqual(service.phase, .ready)
        XCTAssertTrue(FileManager.default.fileExists(atPath: service.backupURL!.path))
        XCTAssertEqual(executor.writes, 0)
        service.cancel()
        XCTAssertEqual(service.phase, .cancelled)
        XCTAssertEqual(executor.writes, 0)
    }
    func testFinalTargetChangeBlocksMockWrite() async {
        let draft = request(); let executor = MobileMockWrite(target: draft.target)
        let service = coordinator(executor)
        await service.prepare(draft)
        executor.changeTarget = true
        await service.confirmWrite()
        XCTAssertEqual(service.phase, .failed)
        XCTAssertEqual(executor.writes, 0)
    }
    func testIncompleteBackupBlocksMockWrite() async {
        let executor = MobileMockWrite(target: request().target); executor.complete = false
        let service = coordinator(executor)
        await service.prepare(request())
        XCTAssertEqual(service.phase, .failed)
        XCTAssertEqual(executor.writes, 0)
    }
    func testConfirmationPerformsMockWriteThenRereadVerification() async {
        let draft = request(); let executor = MobileMockWrite(target: draft.target)
        let service = coordinator(executor)
        await service.prepare(draft); await service.confirmWrite()
        XCTAssertEqual(service.phase, .verified)
        XCTAssertEqual(executor.writes, 1)
        XCTAssertEqual(executor.verifications, 1)
    }
    func testReadOnlyCapabilityClassificationPreserved() {
        XCTAssertTrue(ReadOnlyCapability.permits(.read, readOnly: true))
        XCTAssertTrue(ReadOnlyCapability.permits(.emulate, readOnly: true))
        XCTAssertFalse(ReadOnlyCapability.permits(.keyCheck, readOnly: true))
        XCTAssertFalse(ReadOnlyCapability.permits(.credentialWrite, readOnly: true))
        XCTAssertFalse(ReadOnlyCapability.permits(.backupRestore, readOnly: true))
    }
}

@MainActor private final class MobileMockWrite: CardWriteExecutor {
    let target: PhysicalCardIdentity
    var complete = true
    var changeTarget = false
    var writes = 0
    var backups = 0
    var verifications = 0
    init(target: PhysicalCardIdentity) { self.target = target }
    func supports(_ draft: ControlledWriteDraft) -> Bool { true }
    func inspectTarget() async throws -> WriteTargetEvidence {
        WriteTargetEvidence(identity: changeTarget ? PhysicalCardIdentity(technology: "T5577", frequency: .lf, identifier: "00000000 00000001") : target, fingerprint: String(repeating: "a", count: 64), rawOutput: "Mock inspection")
    }
    func createBackup(for draft: ControlledWriteDraft) async throws -> WriteBackupEvidence {
        backups += 1
        return WriteBackupEvidence(data: Data(repeating: 1, count: 48), completeForPlannedChange: complete, rawOutput: "Mock backup")
    }
    func performWrite(_ draft: ControlledWriteDraft) async throws -> WriteReceipt { writes += 1; return WriteReceipt(rawOutput: "Mock only") }
    func verifyTarget() async throws -> WriteTargetEvidence { verifications += 1; return WriteTargetEvidence(identity: target, fingerprint: String(repeating: "b", count: 64), rawOutput: "Mock verification") }
}
