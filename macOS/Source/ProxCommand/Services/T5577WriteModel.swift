import Foundation
import Observation

@MainActor
@Observable
final class T5577WriteModel {
    private let connection: ConnectionModel
    private let executor: T5577WriteExecutor
    let coordinator: ControlledWriteService
    private(set) var baseline: T5577Snapshot?
    private(set) var inspecting = false
    private(set) var errorMessage: String?
    private(set) var intendedWord: UInt32?
    private var operationID = UUID()

    init(connection: ConnectionModel, evidenceStore: ControlledWriteEvidenceStore? = nil) {
        self.connection = connection
        executor = T5577WriteExecutor(connection: connection)
        coordinator = ControlledWriteService(
            executor: executor, evidenceStore: evidenceStore,
            isReadOnly: { connection.readOnlyMode },
            connectedDevice: { connection.deviceProfile }
        )
    }

    var canInspect: Bool {
        !inspecting && connection.canExecute && connection.activeEndpoint?.transport == .usb &&
            connection.operationProfile?.permits(.controlledWrite) == true &&
            coordinator.phase != .preparing && coordinator.phase != .writing &&
            coordinator.phase != .verifying
    }
    var canPrepare: Bool {
        baseline != nil && !inspecting &&
        ReadOnlyCapability.permits(.t5577DiagnosticWrite, readOnly: connection.readOnlyMode) &&
        connection.canExecute &&
        coordinator.phase != .preparing && coordinator.phase != .ready &&
        coordinator.phase != .writing && coordinator.phase != .verifying
    }

    func inspect() async {
        guard canInspect else { return }
        coordinator.resetForInspection()
        inspecting = true
        errorMessage = nil
        baseline = nil
        intendedWord = nil
        operationID = UUID()
        defer { inspecting = false }
        do {
            baseline = try await executor.readSnapshot()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func prepare() async {
        guard canPrepare, let baseline else { return }
        let value = UInt32.random(in: 1..<UInt32.max)
        intendedWord = value == baseline.page0[1] ? value ^ 0xA5A5A5A5 : value
        guard let intendedWord else { return }
        let draft = ControlledWriteDraft(
            cardID: operationID, target: baseline.identity, protocolKind: .t5577DataBlock1,
            changeSummary: "Write a test marker to T5577 data block 1",
            expectedBeforeFingerprint: baseline.fingerprint,
            expectedAfterFingerprint: baseline.replacingDataBlock1(with: intendedWord).fingerprint,
            intendedWord: intendedWord
        )
        await coordinator.prepare(draft)
        errorMessage = coordinator.errorMessage
    }

    func cancel() {
        coordinator.cancel()
    }

    func confirm() async {
        await coordinator.confirmWrite()
        errorMessage = coordinator.errorMessage
    }
}
