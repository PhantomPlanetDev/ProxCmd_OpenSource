import Foundation

@MainActor
final class T5577WriteExecutor: CardWriteExecutor {
    private let connection: ConnectionModel
    private var lastSnapshot: T5577Snapshot?

    init(connection: ConnectionModel) {
        self.connection = connection
    }

    func readSnapshot() async throws -> T5577Snapshot {
        try await captureSnapshot()
    }

    func supports(_ draft: ControlledWriteDraft) -> Bool {
        draft.protocolKind == .t5577DataBlock1 &&
        draft.target.technology == "T5577" &&
        draft.target.frequency == .lf &&
        draft.intendedWord != nil
    }

    func inspectTarget() async throws -> WriteTargetEvidence {
        let snapshot = try await captureSnapshot()
        lastSnapshot = snapshot
        return WriteTargetEvidence(identity: snapshot.identity, fingerprint: snapshot.fingerprint,
                                   rawOutput: snapshot.rawOutput)
    }

    func createBackup(for draft: ControlledWriteDraft) async throws -> WriteBackupEvidence {
        guard let previous = lastSnapshot else { throw ControlledWriteError.missingPrerequisite }
        let snapshot = try await captureSnapshot()
        guard snapshot.identity == previous.identity,
              snapshot.fingerprint == previous.fingerprint,
              snapshot.fingerprint == draft.expectedBeforeFingerprint else {
            throw ControlledWriteError.targetMismatch
        }
        lastSnapshot = snapshot
        return WriteBackupEvidence(data: snapshot.backupData, completeForPlannedChange: true,
                                   rawOutput: snapshot.rawOutput)
    }

    func performWrite(_ draft: ControlledWriteDraft) async throws -> WriteReceipt {
        guard supports(draft), let word = draft.intendedWord else {
            throw ControlledWriteError.unsupported
        }
        let raw = try await connection.executeT5577(.writeDataBlock1(word))
        let expected = String(format: "Writing page 0  block: 01  data: 0x%08X", word)
        guard raw.contains(expected),
              !raw.localizedCaseInsensitiveContains("Write failed") else {
            throw ControlledWriteError.writeFailed
        }
        return WriteReceipt(rawOutput: raw)
    }

    func verifyTarget() async throws -> WriteTargetEvidence {
        let snapshot = try await captureSnapshot()
        lastSnapshot = snapshot
        return WriteTargetEvidence(identity: snapshot.identity, fingerprint: snapshot.fingerprint,
                                   rawOutput: snapshot.rawOutput)
    }

    private func captureSnapshot() async throws -> T5577Snapshot {
        let detect = try await connection.executeT5577(.detect)
        let dump = try await connection.executeT5577(.dump)
        return try T5577SnapshotParser.parse(detect: detect, dump: dump)
    }
}
