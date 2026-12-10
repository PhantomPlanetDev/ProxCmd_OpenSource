import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct T5577WriteTests {
    private func fixture(_ name: String) throws -> String {
        let url = try #require(Bundle(for: T5577FixtureBundle.self).url(forResource: name, withExtension: "txt"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    @Test func guideShapedOutputRequiresCompleteUnprotectedTraceableMemory() throws {
        let detect = try fixture("t5577-detect-guide-shape")
        let dump = try fixture("t5577-dump-guide-shape")
        let snapshot = try T5577SnapshotParser.parse(detect: detect, dump: dump)
        let guideDump = dump.replacingOccurrences(of: "[+] Page 0", with: "[+] Reading Page 0:")
            .replacingOccurrences(of: "[+] Page 1", with: "[+] Reading Page 1:")
        #expect(try T5577SnapshotParser.parse(detect: detect, dump: guideDump).fingerprint == snapshot.fingerprint)
        #expect(snapshot.configuration == "000880E0")
        #expect(snapshot.trace == "12345678 23456789")
        #expect(snapshot.backupData.count == 48)
        #expect(snapshot.replacingDataBlock1(with: 0xAABBCCDD).fingerprint != snapshot.fingerprint)
        #expect(throws: T5577SnapshotError.self) {
            try T5577SnapshotParser.parse(detect: detect.replacingOccurrences(of: "Password set...... No", with: "Password set...... Yes"), dump: dump)
        }
        #expect(throws: T5577SnapshotError.self) {
            try T5577SnapshotParser.parse(detect: detect, dump: dump.replacingOccurrences(of: "[+]  07 |", with: "[+]  08 |"))
        }
        #expect(throws: T5577SnapshotError.self) {
            try T5577SnapshotParser.parse(detect: detect.replacingOccurrences(of: "T55x7", with: "Q5"), dump: dump)
        }
        #expect(throws: T5577SnapshotError.self) {
            try T5577SnapshotParser.parse(detect: detect, dump: dump.replacingOccurrences(of: "12345678", with: "00000000"))
        }
    }

    @Test func livePM5OutputProducesCompleteSnapshot() throws {
        let before = try fixture("t5577-before-live")
        let after = try fixture("t5577-after-live")
        let snapshot = try parseLiveOutput(before)
        let verified = try parseLiveOutput(after)
        #expect(snapshot.configuration == "00107060")
        #expect(snapshot.trace == "E01500D0 E2B9DB3C")
        #expect(snapshot.modulation == "FSK2a")
        #expect(snapshot.bitRate == "4 - RF/50")
        #expect(snapshot.page0[1] == 0x1D555955)
        #expect(snapshot.page1[3] == 0x00A00003)
        #expect(snapshot.backupData.count == 48)
        #expect(verified.identity == snapshot.identity)
        #expect(verified.configuration == snapshot.configuration)
        #expect(verified.page0[1] == 0x6EA70797)
        #expect(verified.fingerprint == snapshot.replacingDataBlock1(with: 0x6EA70797).fingerprint)
    }

    private func parseLiveOutput(_ output: String) throws -> T5577Snapshot {
        let marker = "[usb|script] pm5 --> lf t55xx dump --ns"
        let range = try #require(output.range(of: marker))
        return try T5577SnapshotParser.parse(detect: String(output[..<range.lowerBound]),
                                             dump: String(output[range.lowerBound...]))
    }

    @Test func readOnlyCancelAndSuccessfulVerifiedWriteUseOneSession() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "T5577-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = try FakeT5577Transport(version: fixture("pm5-hw-version-live"),
                                               detect: fixture("t5577-detect-guide-shape"))
        let connection = connected(transport)
        let model = T5577WriteModel(connection: connection,
                                   evidenceStore: ControlledWriteEvidenceStore(rootURL: root))
        #expect(connection.status == .connected)
        #expect(connection.errorMessage == nil)
        await model.inspect()
        #expect(model.errorMessage == nil)
        #expect(model.baseline?.trace == "12345678 23456789")
        #expect(connection.readOnlyMode)
        await model.prepare()
        #expect(model.coordinator.phase == .idle)
        #expect(transport.writeCount == 0)
        connection.readOnlyMode = false
        await model.prepare()
        #expect(model.coordinator.phase == .ready)
        #expect(transport.writeCount == 0)
        model.cancel()
        #expect(model.coordinator.phase == .cancelled)
        #expect(transport.writeCount == 0)
        await model.prepare()
        let backup = try #require(model.coordinator.backupURL)
        #expect(FileManager.default.fileExists(atPath: backup.path))
        #expect(try ControlledWriteEvidenceStore(rootURL: root).verifyBackup(for: #require(model.coordinator.record)))
        let writtenWord = try #require(model.intendedWord)
        await model.confirm()
        #expect(transport.writeCount == 1)
        #expect(model.coordinator.phase == .verified)
        #expect(model.coordinator.record?.verified == true)
        #expect(connection.status == .connected)
        #expect(transport.connectionCount == 1)
        await model.inspect()
        #expect(model.coordinator.phase == .idle)
        #expect(model.baseline?.page0[1] == writtenWord)
    }

    @Test func targetSwapAndBackupTamperingStopBeforeWrite() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "T5577-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = try FakeT5577Transport(version: fixture("pm5-hw-version-live"),
                                               detect: fixture("t5577-detect-guide-shape"))
        let connection = connected(transport)
        connection.readOnlyMode = false
        let model = T5577WriteModel(connection: connection,
                                   evidenceStore: ControlledWriteEvidenceStore(rootURL: root))
        await model.inspect()
        transport.trace1 = 0x3456789A
        await model.prepare()
        #expect(model.coordinator.phase == .failed)
        #expect(model.coordinator.failureKind == .targetChanged)
        #expect(transport.writeCount == 0)
        transport.trace1 = 0x12345678
        await model.prepare()
        let backup = try #require(model.coordinator.backupURL)
        try Data([0xFF]).write(to: backup)
        await model.confirm()
        #expect(model.coordinator.phase == .failed)
        #expect(model.coordinator.failureKind == .backupFailed)
        #expect(transport.writeCount == 0)
    }

    @Test func executorFailureVerificationMismatchAndUnsupportedTargetNeverReportSuccess() async throws {
        let detect = try fixture("t5577-detect-guide-shape")
        let version = try fixture("pm5-hw-version-live")
        for failure in [FakeT5577Transport.Failure.write, .verification] {
            let root = FileManager.default.temporaryDirectory.appending(path: "T5577-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            let transport = FakeT5577Transport(version: version, detect: detect)
            let connection = connected(transport)
            connection.readOnlyMode = false
            let model = T5577WriteModel(connection: connection,
                                       evidenceStore: ControlledWriteEvidenceStore(rootURL: root))
            await model.inspect()
            await model.prepare()
            transport.failure = failure
            await model.confirm()
            #expect(model.coordinator.phase == .failed)
            #expect(model.coordinator.record?.verified == false)
            #expect(model.coordinator.failureKind == (failure == .write ? .writeFailed : .verificationFailed))
        }
        let unsupported = FakeT5577Transport(version: version,
            detect: detect.replacingOccurrences(of: "T55x7", with: "Q5"))
        let model = T5577WriteModel(connection: connected(unsupported))
        await model.inspect()
        #expect(model.baseline == nil)
        #expect(unsupported.writeCount == 0)
    }

    @Test func terminalRejectsEveryT5577WriteRoute() {
        for input in [
            "lf t55xx write -b 1 -d 12345678",
            "lf t55xx restore -f backup.bin",
            "lf t55xx protect -p 12345678",
            "lf em 410x clone --id 1234567890"
        ] {
            #expect(throws: TerminalCommandError.self) { try TerminalCommandPolicy.validate(input) }
        }
        #expect(T5577Command.detect.risk == .readOnly)
        #expect(T5577Command.dump.risk == .readOnly)
        #expect(T5577Command.writeDataBlock1(0x12345678).risk == .write)
    }

    private func connected(_ transport: FakeT5577Transport) -> ConnectionModel {
        let connection = ConnectionModel(transport: transport, clientURL: URL(fileURLWithPath: "/usr/bin/true"),
                                         automaticallyConnect: false)
        connection.connect()
        return connection
    }
}

private final class T5577FixtureBundle: NSObject {}

@MainActor
private final class FakeT5577Transport: DeviceTransport {
    enum Failure: Equatable { case none, write, verification }
    var onOutput: ((Data) -> Void)?
    var onExit: ((Int32) -> Void)?
    var onCommandCompleted: (() -> Void)?
    var onFailure: ((String) -> Void)?
    var onEmulationStarted: (() -> Void)?
    var failure = Failure.none
    var trace1: UInt32 = 0x12345678
    var trace2: UInt32 = 0x23456789
    var dataBlock1: UInt32 = 0
    var writeCount = 0
    var connectionCount = 0
    private let version: String
    private let detect: String
    private let endpoint = ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem-test")

    init(version: String, detect: String) {
        self.version = version
        self.detect = detect
    }

    func availableEndpoints() -> [ConnectionEndpoint] { [endpoint] }
    func connect(executable: URL, endpoint: ConnectionEndpoint) throws { connectionCount += 1 }
    func disconnect() {}
    func send(_ command: DeviceCommand) throws {
        guard command == .version else { throw CocoaError(.featureUnsupported) }
        emit(version)
    }
    func sendT5577(_ command: T5577Command) throws {
        switch command {
        case .detect: emit(detect)
        case .dump: emit(dump())
        case .verifyCredential: emit("")
        case .writeDataBlock1(let word):
            writeCount += 1
            if failure == .write { throw ControlledWriteError.writeFailed }
            if failure != .verification { dataBlock1 = word }
            emit(String(format: "[=] Writing page 0  block: 01  data: 0x%08X\n[+] Write OK, validation successful\n", word))
        case .restorePage0Block:
            throw CocoaError(.featureUnsupported)
        }
    }
    private func emit(_ text: String) {
        onOutput?(Data(text.utf8))
        onCommandCompleted?()
    }
    private func dump() -> String {
        let pages: [[UInt32]] = [[0x000880E0, dataBlock1, 0, 0, 0, 0, 0, 0],
                                 [0x000880E0, trace1, trace2, 0]]
        var lines: [String] = []
        for (page, words) in pages.enumerated() {
            lines.append(String(format: "[+] Page %d", page))
            lines.append("[+] blk | hex data | binary                           | ascii")
            lines.append("[+] ----+----------+----------------------------------+-------")
            for (block, word) in words.enumerated() {
                lines.append(String(format: "[+]  %02d | %08X | %@ | ....", block, word,
                                    String(word, radix: 2).leftPadded(to: 32)))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

private extension String {
    func leftPadded(to count: Int) -> String {
        String(repeating: "0", count: max(0, count - self.count)) + self
    }
}
