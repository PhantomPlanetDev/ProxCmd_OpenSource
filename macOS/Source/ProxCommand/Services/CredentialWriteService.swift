import CryptoKit
import Foundation
import Observation

@MainActor
@Observable
final class CredentialWriteService {
    private(set) var phase = ControlledWritePhase.idle
    private(set) var target: T5577Snapshot?
    private(set) var source: SavedCard?
    private(set) var errorMessage: String?
    private(set) var backupURL: URL?
    private(set) var verificationOutput: String?
    private(set) var cloneVerification: CloneVerificationResult?
    private let connection: ConnectionModel
    private let root: URL
    private var backupHash: String?
    private(set) var stopRequested = false
    var canRequestStop: Bool { phase == .preparing || phase == .ready || phase == .writing || phase == .verifying }

    func requestStop() {
        guard canRequestStop else { return }
        stopRequested = true
        if phase == .ready { cancel() }
        else if phase == .preparing { _ = connection.cancelOperation() }
    }

    init(connection: ConnectionModel, root: URL? = nil) {
        self.connection = connection
        self.root = root ?? ControlledWriteEvidenceStore().rootURL
    }

    func prepare(_ card: SavedCard) async {
        guard phase != .preparing && phase != .writing && phase != .verifying else { return }
        reset()
        guard ReadOnlyCapability.permits(.credentialWrite, readOnly: connection.readOnlyMode) else {
            fail(ControlledWriteError.readOnly)
            return
        }
        guard CredentialWriteCommand(card: card) != nil else { fail(ControlledWriteError.unsupported); return }
        phase = .preparing
        do {
            let snapshot = try await T5577WriteExecutor(connection: connection).readSnapshot()
            guard !stopRequested else { throw CancellationError() }
            guard ReadOnlyCapability.permits(.credentialWrite, readOnly: connection.readOnlyMode),
                  connection.canExecute else { throw ControlledWriteError.readOnly }
            let directory = root.appending(path: card.id.uuidString)
                .appending(path: "write-evidence").appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            let backup = directory.appending(path: "backup.bin")
            try snapshot.backupData.write(to: backup, options: .atomic)
            try saveOutput(snapshot.rawOutput, to: directory.appending(path: "before-output.txt"))
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
            backupHash = digest(snapshot.backupData)
            backupURL = backup
            source = card
            target = snapshot
            phase = .ready
        } catch { fail(error) }
    }

    func confirm() async {
        guard phase == .ready, let source, let target,
              let command = CredentialWriteCommand(card: source), let backupURL,
              let backupHash else { fail(ControlledWriteError.wrongPhase); return }
        guard ReadOnlyCapability.permits(.credentialWrite, readOnly: connection.readOnlyMode) else {
            fail(ControlledWriteError.readOnly)
            return
        }
        do {
            let current = try await T5577WriteExecutor(connection: connection).readSnapshot()
            guard current.identity == target.identity, current.fingerprint == target.fingerprint else {
                throw ControlledWriteError.targetMismatch
            }
            guard digest(try Data(contentsOf: backupURL)) == backupHash else {
                throw ControlledWriteError.incompleteBackup
            }
            guard ReadOnlyCapability.permits(.credentialWrite, readOnly: connection.readOnlyMode),
                  connection.canExecute else { throw ControlledWriteError.readOnly }
            guard !stopRequested, phase == .ready else { throw CancellationError() }
            phase = .writing
            let receipt = try await connection.executeCredentialWrite(command)
            try saveOutput(receipt, to: backupURL.deletingLastPathComponent().appending(path: "write-output.txt"))
            guard receipt.components(separatedBy: .newlines).contains("[+] Done!") else {
                throw ControlledWriteError.writeFailed
            }
            phase = .verifying
            let scanOutput = try await connection.executeCredentialWrite(.verifyLFScan)
            let scan = ScanResultParser.parse(scanOutput, command: .lfSearch)
            let after = try await T5577WriteExecutor(connection: connection).readSnapshot()
            verificationOutput = scanOutput + "\n" + after.rawOutput
            if let verificationOutput {
                try saveOutput(verificationOutput, to: backupURL.deletingLastPathComponent().appending(path: "after-output.txt"))
            }
            cloneVerification = CloneVerificationResult.evaluate(command: command, source: source,
                                                                  targetBefore: target, targetAfter: after, scan: scan)
            guard cloneVerification?.verified == true else {
                throw ControlledWriteError.verificationMismatch
            }
            phase = .verified
            errorMessage = stopRequested ? "Write ended after verification. The completed write was not undone." : nil
        } catch { fail(error) }
    }

    func cancel() {
        guard phase == .ready else { return }
        stopRequested = true
        phase = .cancelled
        source = nil
        target = nil
    }

    func reset() {
        guard phase != .preparing && phase != .writing && phase != .verifying else { return }
        stopRequested = false
        phase = .idle
        source = nil
        target = nil
        errorMessage = nil
        backupURL = nil
        backupHash = nil
        verificationOutput = nil
        cloneVerification = nil
    }

    private func fail(_ error: Error) {
        if error is CancellationError && stopRequested {
            phase = .cancelled
            errorMessage = "Write cancelled before any card data was changed."
        } else {
            phase = .failed
            errorMessage = error.localizedDescription
        }
    }

    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func saveOutput(_ output: String, to url: URL) throws {
        try output.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
