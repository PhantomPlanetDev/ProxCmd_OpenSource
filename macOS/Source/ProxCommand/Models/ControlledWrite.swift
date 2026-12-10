import Foundation

enum ControlledWriteProtocol: String, Codable {
    case iclassApplicationBlock
    case t5577DataBlock1
}

struct ControlledWriteDraft {
    let cardID: UUID
    let target: PhysicalCardIdentity
    let protocolKind: ControlledWriteProtocol
    let changeSummary: String
    let expectedBeforeFingerprint: String
    let expectedAfterFingerprint: String
    var intendedWord: UInt32? = nil
}

struct WriteTargetEvidence {
    let identity: PhysicalCardIdentity
    let fingerprint: String
    let rawOutput: String
}

struct WriteBackupEvidence {
    let data: Data
    let completeForPlannedChange: Bool
    let rawOutput: String
}

struct WriteReceipt {
    let rawOutput: String
}

struct ControlledWriteReview {
    let draft: ControlledWriteDraft
    let before: WriteTargetEvidence
    let backup: WriteBackupEvidence
    let evidenceID: UUID
}

enum ControlledWritePhase: Equatable {
    case idle
    case preparing
    case ready
    case writing
    case verifying
    case verified
    case failed
    case cancelled
}

enum ControlledWriteFailure: String {
    case backupFailed = "BACKUP FAILED"
    case unsupportedTarget = "UNSUPPORTED TARGET"
    case targetChanged = "TARGET LOST / CHANGED"
    case writeFailed = "WRITE FAILED"
    case verificationFailed = "WRITE COMPLETED BUT VERIFICATION FAILED"
    case blocked = "WRITE BLOCKED"
}

struct ControlledWriteRecord: Codable, Identifiable {
    let id: UUID
    let cardID: UUID
    let protocolKind: ControlledWriteProtocol
    let target: PhysicalCardIdentity
    let changeSummary: String
    let beforeFingerprint: String
    let expectedAfterFingerprint: String
    let intendedWord: UInt32?
    let backupSHA256: String
    let createdAt: Date
    var writeStarted: Bool
    var verified: Bool
    var failure: String?
}

enum ControlledWriteError: LocalizedError {
    case readOnly
    case unsupported
    case disconnected
    case targetMismatch
    case incompleteBackup
    case missingPrerequisite
    case wrongPhase
    case writeFailed
    case verificationMismatch

    var errorDescription: String? {
        switch self {
        case .readOnly: "Read-Only Mode blocks physical-card writing."
        case .unsupported: "No validated write path is available for this tag."
        case .disconnected: "A supported device is not connected."
        case .targetMismatch: "The card changed. No write was started."
        case .incompleteBackup: "A complete pre-write backup is required."
        case .missingPrerequisite: "Required write information is missing."
        case .wrongPhase: "Prepare and confirm this write first."
        case .writeFailed: "The write command did not confirm completion."
        case .verificationMismatch: "The card could not be verified after writing."
        }
    }
}
