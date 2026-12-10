import Foundation
import Observation

@MainActor
@Observable
final class ControlledWriteService {
    private(set) var phase = ControlledWritePhase.idle
    private(set) var review: ControlledWriteReview?
    private(set) var record: ControlledWriteRecord?
    private(set) var errorMessage: String?
    private(set) var failureKind: ControlledWriteFailure?
    private let executor: any CardWriteExecutor
    private let evidenceStore: ControlledWriteEvidenceStore
    private let isReadOnly: () -> Bool
    private let connectedDevice: () -> DeviceProfile?

    var backupURL: URL? {
        record.map(evidenceStore.backupURL(for:))
    }

    init(executor: (any CardWriteExecutor)? = nil,
         evidenceStore: ControlledWriteEvidenceStore? = nil,
         isReadOnly: @escaping () -> Bool,
         connectedDevice: @escaping () -> DeviceProfile?) {
        self.executor = executor ?? UnavailableCardWriteExecutor()
        self.evidenceStore = evidenceStore ?? ControlledWriteEvidenceStore()
        self.isReadOnly = isReadOnly
        self.connectedDevice = connectedDevice
    }

    func canOffer(_ draft: ControlledWriteDraft) -> Bool {
        ReadOnlyCapability.permits(.t5577DiagnosticWrite, readOnly: isReadOnly()) &&
            eligibleDevice && validDraft(draft) && executor.supports(draft)
    }

    func prepare(_ draft: ControlledWriteDraft) async {
        guard phase == .idle || phase == .failed || phase == .cancelled || phase == .verified else {
            fail(.wrongPhase)
            return
        }
        guard ReadOnlyCapability.permits(.t5577DiagnosticWrite, readOnly: isReadOnly()) else {
            fail(.readOnly)
            return
        }
        guard eligibleDevice else { fail(.disconnected); return }
        guard validDraft(draft) else { fail(.missingPrerequisite); return }
        guard executor.supports(draft) else { fail(.unsupported); return }
        phase = .preparing
        review = nil
        record = nil
        errorMessage = nil
        failureKind = nil
        do {
            let before = try await executor.inspectTarget()
            guard before.identity == draft.target,
                  before.fingerprint == draft.expectedBeforeFingerprint else {
                throw ControlledWriteError.targetMismatch
            }
            let backup = try await executor.createBackup(for: draft)
            guard backup.completeForPlannedChange, !backup.data.isEmpty,
                  draft.protocolKind != .t5577DataBlock1 || backup.data.count == 48 else {
                throw ControlledWriteError.incompleteBackup
            }
            guard ReadOnlyCapability.permits(.t5577DiagnosticWrite, readOnly: isReadOnly()),
                  eligibleDevice else { throw ControlledWriteError.readOnly }
            let prepared = ControlledWriteReview(draft: draft, before: before,
                                                 backup: backup, evidenceID: UUID())
            let saved = try evidenceStore.saveBefore(prepared)
            review = prepared
            record = saved
            phase = .ready
        } catch {
            phase = .failed
            errorMessage = error.localizedDescription
            failureKind = classify(error, afterWrite: false, duringBackup: true)
        }
    }

    func cancel() {
        guard phase == .ready else { return }
        review = nil
        phase = .cancelled
        errorMessage = nil
        failureKind = nil
    }

    func resetForInspection() {
        guard phase != .preparing && phase != .writing && phase != .verifying else { return }
        review = nil
        record = nil
        phase = .idle
        errorMessage = nil
        failureKind = nil
    }

    func confirmWrite() async {
        guard phase == .ready, let review, let record else { fail(.wrongPhase); return }
        guard ReadOnlyCapability.permits(.t5577DiagnosticWrite, readOnly: isReadOnly()) else {
            fail(.readOnly)
            return
        }
        guard eligibleDevice, executor.supports(review.draft) else { fail(.disconnected); return }
        do {
            let current = try await executor.inspectTarget()
            guard current.identity == review.draft.target,
                  current.fingerprint == review.before.fingerprint else {
                throw ControlledWriteError.targetMismatch
            }
            guard try evidenceStore.verifyBackup(for: record) else {
                throw ControlledWriteError.incompleteBackup
            }
            guard ReadOnlyCapability.permits(.t5577DiagnosticWrite, readOnly: isReadOnly()),
                  eligibleDevice else { throw ControlledWriteError.readOnly }
            self.record = try evidenceStore.saveAfter(record, receipt: nil, verification: nil, failure: nil)
            phase = .writing
            let receipt = try await executor.performWrite(review.draft)
            phase = .verifying
            do {
                let after = try await executor.verifyTarget()
                let verified = after.identity == review.draft.target &&
                    after.fingerprint == review.draft.expectedAfterFingerprint
                let failure = verified ? nil : ControlledWriteError.verificationMismatch.localizedDescription
                self.record = try evidenceStore.saveAfter(record, receipt: receipt,
                                                          verification: after, failure: failure)
                if verified {
                    phase = .verified
                    errorMessage = nil
                    failureKind = nil
                } else {
                    phase = .failed
                    errorMessage = failure
                    failureKind = .verificationFailed
                }
            } catch {
                self.record = try? evidenceStore.saveAfter(record, receipt: receipt,
                                                           verification: nil, failure: error.localizedDescription)
                phase = .failed
                errorMessage = error.localizedDescription
                failureKind = .verificationFailed
            }
        } catch {
            let writeWasStarted = phase == .writing || phase == .verifying
            if phase == .writing {
                self.record = try? evidenceStore.saveAfter(record, receipt: nil,
                                                           verification: nil, failure: error.localizedDescription)
            }
            phase = .failed
            errorMessage = error.localizedDescription
            failureKind = classify(error, afterWrite: writeWasStarted, duringBackup: false)
        }
    }

    private var eligibleDevice: Bool {
        guard let profile = connectedDevice() else { return false }
        return DeviceOperationProfiles.profile(for: profile)?.permits(.controlledWrite) == true &&
            profile.connection.state == .connected &&
            profile.connection.transport == .usb &&
            profile.capabilities.contains(.cardInformation)
    }

    private func validDraft(_ draft: ControlledWriteDraft) -> Bool {
        guard !draft.changeSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !draft.expectedBeforeFingerprint.isEmpty,
              !draft.expectedAfterFingerprint.isEmpty else { return false }
        switch draft.protocolKind {
        case .iclassApplicationBlock:
            return false
        case .t5577DataBlock1:
            let tracePattern = #"^[0-9A-Fa-f]{8} [0-9A-Fa-f]{8}$"#
            return draft.target.frequency == .lf &&
                draft.target.technology == "T5577" &&
                draft.target.identifier.range(of: tracePattern, options: .regularExpression) != nil &&
                draft.intendedWord != nil &&
                draft.expectedBeforeFingerprint.count == 64 &&
                draft.expectedAfterFingerprint.count == 64
        }
    }

    private func fail(_ error: ControlledWriteError) {
        phase = .failed
        errorMessage = error.localizedDescription
        failureKind = classify(error, afterWrite: false, duringBackup: false)
    }

    private func classify(_ error: Error, afterWrite: Bool, duringBackup: Bool) -> ControlledWriteFailure {
        if let controlled = error as? ControlledWriteError {
            switch controlled {
            case .targetMismatch, .disconnected: return .targetChanged
            case .incompleteBackup: return .backupFailed
            case .unsupported, .missingPrerequisite: return .unsupportedTarget
            case .writeFailed: return .writeFailed
            case .verificationMismatch: return afterWrite ? .verificationFailed : .blocked
            case .readOnly, .wrongPhase: return .blocked
            }
        }
        if duringBackup { return .backupFailed }
        return afterWrite ? .writeFailed : .blocked
    }
}
