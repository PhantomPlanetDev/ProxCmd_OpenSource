import Foundation

@MainActor
protocol CardWriteExecutor {
    func supports(_ draft: ControlledWriteDraft) -> Bool
    func inspectTarget() async throws -> WriteTargetEvidence
    func createBackup(for draft: ControlledWriteDraft) async throws -> WriteBackupEvidence
    func performWrite(_ draft: ControlledWriteDraft) async throws -> WriteReceipt
    func verifyTarget() async throws -> WriteTargetEvidence
}

struct UnavailableCardWriteExecutor: CardWriteExecutor {
    func supports(_ draft: ControlledWriteDraft) -> Bool { false }
    func inspectTarget() async throws -> WriteTargetEvidence { throw ControlledWriteError.unsupported }
    func createBackup(for draft: ControlledWriteDraft) async throws -> WriteBackupEvidence {
        throw ControlledWriteError.unsupported
    }
    func performWrite(_ draft: ControlledWriteDraft) async throws -> WriteReceipt {
        throw ControlledWriteError.unsupported
    }
    func verifyTarget() async throws -> WriteTargetEvidence { throw ControlledWriteError.unsupported }
}
