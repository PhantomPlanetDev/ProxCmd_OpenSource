import CryptoKit
import Foundation
import Observation

enum T5577BackupPhase: Equatable {
    case idle
    case inspecting
    case readyToRestore
    case restoring
    case verified
    case failed
}

@MainActor
@Observable
final class T5577BackupService {
    private(set) var phase = T5577BackupPhase.idle
    private(set) var backups: [NamedT5577Backup] = []
    private(set) var selected: NamedT5577Backup?
    private(set) var lastCreated: NamedT5577Backup?
    private(set) var errorMessage: String?
    private(set) var defaultName = ""
    private let connection: ConnectionModel
    private let library: CardLibrary
    private let store: NamedT5577BackupStore
    private let evidenceRoot: URL
    private var plan: T5577RestorePlan?
    private var safetyBackupURL: URL?
    private(set) var stopRequested = false

    func requestStop() {
        guard phase == .inspecting || phase == .readyToRestore || phase == .restoring else { return }
        stopRequested = true
        if phase == .readyToRestore { cancelRestore() }
        else if phase == .inspecting { _ = connection.cancelOperation() }
    }

    init(connection: ConnectionModel, library: CardLibrary,
         store: NamedT5577BackupStore = NamedT5577BackupStore(),
         evidenceRoot: URL? = nil) {
        self.connection = connection
        self.library = library
        self.store = store
        self.evidenceRoot = evidenceRoot ?? ControlledWriteEvidenceStore().rootURL
            .appending(path: "Restores")
        self.defaultName = NamedT5577BackupStore.defaultName(cardName: nil)
        reload()
    }

    func reload() {
        do { backups = try store.load(); errorMessage = nil }
        catch { errorMessage = error.localizedDescription }
    }

    func suggestedName() {
        defaultName = NamedT5577BackupStore.defaultName(cardName: nil)
    }

    func create(name: String) async {
        stopRequested = false
        phase = .inspecting
        errorMessage = nil
        do {
            let snapshot = try await T5577WriteExecutor(connection: connection).readSnapshot()
            let card = library.cards.first { $0.identity == snapshot.identity }
            lastCreated = try store.save(snapshot: snapshot, name: name, cardID: card?.id)
            reload()
            phase = .idle
        } catch { fail(error) }
    }

    func prepareRestore(_ backup: NamedT5577Backup) async {
        stopRequested = false
        guard ReadOnlyCapability.permits(.backupRestore, readOnly: connection.readOnlyMode) else {
            fail(ControlledWriteError.readOnly)
            return
        }
        phase = .inspecting
        errorMessage = nil
        do {
            let bytes = try store.verifiedData(for: backup)
            let current = try await T5577WriteExecutor(connection: connection).readSnapshot()
            let prepared = try T5577RestorePlan.prepare(backup: backup, bytes: bytes, target: current)
            guard !prepared.blocks.isEmpty else { throw ControlledWriteError.missingPrerequisite }
            let directory = evidenceRoot.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            let safety = directory.appending(path: "pre-restore-backup.bin")
            try current.backupData.write(to: safety, options: .atomic)
            try current.rawOutput.write(to: directory.appending(path: "before-output.txt"),
                                        atomically: true, encoding: .utf8)
            guard try Data(contentsOf: safety) == current.backupData else {
                throw ControlledWriteError.incompleteBackup
            }
            selected = backup
            safetyBackupURL = safety
            plan = prepared
            phase = .readyToRestore
        } catch { fail(error) }
    }

    func confirmRestore() async {
        guard phase == .readyToRestore, let plan, let selected, let safetyBackupURL else {
            fail(ControlledWriteError.wrongPhase)
            return
        }
        guard ReadOnlyCapability.permits(.backupRestore, readOnly: connection.readOnlyMode) else {
            fail(ControlledWriteError.readOnly)
            return
        }
        do {
            let current = try await T5577WriteExecutor(connection: connection).readSnapshot()
            guard current.fingerprint == plan.beforeFingerprint,
                  current.identity.identifier == selected.physicalIdentifier,
                  try Data(contentsOf: safetyBackupURL) == current.backupData,
                  try store.verifiedData(for: selected) == plan.expectedData else {
                throw ControlledWriteError.targetMismatch
            }
            guard !stopRequested else { throw CancellationError() }
            phase = .restoring
            for block in plan.blocks {
                if stopRequested {
                    let observed = try await T5577WriteExecutor(connection: connection).readSnapshot()
                    try observed.rawOutput.write(to: safetyBackupURL.deletingLastPathComponent().appending(path: "stopped-output.txt"), atomically: true, encoding: .utf8)
                    throw CancellationError()
                }
                guard !connection.readOnlyMode, connection.canExecute else { throw ControlledWriteError.readOnly }
                let output = try await connection.executeT5577(.restorePage0Block(block.index, block.value))
                let expected = String(format: "Writing page 0  block: %02d  data: 0x%08X", block.index, block.value)
                guard output.contains(expected), output.contains("Write OK, validation successful"),
                      !output.localizedCaseInsensitiveContains("Write failed") else {
                    throw ControlledWriteError.writeFailed
                }
            }
            let after = try await T5577WriteExecutor(connection: connection).readSnapshot()
            try after.rawOutput.write(to: safetyBackupURL.deletingLastPathComponent().appending(path: "after-output.txt"),
                                      atomically: true, encoding: .utf8)
            guard plan.verify(after) else { throw ControlledWriteError.verificationMismatch }
            phase = .verified
            errorMessage = nil
        } catch { fail(error) }
    }

    func cancelRestore() {
        guard phase == .readyToRestore else { return }
        selected = nil
        plan = nil
        phase = .idle
    }

    private func fail(_ error: Error) {
        let partiallyRestored = phase == .restoring
        phase = .failed
        errorMessage = error is CancellationError ?
            (partiallyRestored ? "Restore stopped between verified blocks. Card data may be partially restored; the safety backup is retained." : "Operation cancelled before any restore write.") : error.localizedDescription
    }
}
