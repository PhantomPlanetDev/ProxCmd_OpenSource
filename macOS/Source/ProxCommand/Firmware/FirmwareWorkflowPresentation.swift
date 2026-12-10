import Foundation

struct FirmwareWorkflowPresentation {
    let workflow: FirmwareUpdateWorkflow

    var title: String {
        switch workflow.phase {
        case .complete: "Main Firmware Updated"
        case .failed where workflow.transferFinished: "Firmware Installed — Verification Needed"
        case .failed where workflow.installationStarted: "Update Failed"
        case .failed, .preparationFailed: "Update Blocked"
        default: workflow.phase.rawValue
        }
    }

    static func conciseReason(_ diagnostic: String) -> String {
        let line = diagnostic.components(separatedBy: .newlines)
            .first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })?
            .replacingOccurrences(of: "Managed build failed: ", with: "") ?? ""
        let errors: [FirmwarePreparationError] = [.unsupportedSource, .incompleteSource, .sourceUnavailable,
            .toolchainUnavailable, .buildFailed, .missingComponent, .integrityMismatch, .runtimeInstallFailed,
            .runtimeActivationFailed, .runtimeInUse, .clientVerificationFailed, .unsupportedArchitecture,
            .toolchainIntegrityFailed, .sourceRevisionMismatch, .invalidFullimage]
        let reasons = errors.compactMap(\.errorDescription) + [
            "Built client identity does not match the selected source.",
            "Prepared client files or build configuration failed integrity verification.",
            "Could not read the prepared client's version information."]
        return reasons.contains(line) ? line : "The check could not complete. Check the source and build tools, then try again."
    }

    var message: String {
        if workflow.phase == .complete { return "The firmware was installed and verified successfully." }
        let reason = workflow.failure?.userMessage ?? "The update could not start."
        if workflow.transferFinished {
            return "Main Firmware transfer completed. " + reason + " Keep the same PM5 connected in normal mode and choose Retry Verification. This does not flash again."
        }
        if workflow.installationStarted {
            return "Installation did not finish successfully. " + reason + " Keep the PM5 connected."
        }
        let detail = workflow.failure == .preparationFailed || workflow.failure == .clientVerificationFailed ?
            " " + Self.conciseReason(workflow.diagnostic) : ""
        return reason + detail + " No firmware was written."
    }

    var stages: [(String, String)] {
        let phase = workflow.phase
        let position: Int
        switch phase {
        case .ready: position = 0
        case .awaitingBootloader, .verifyingBootloader: position = 1
        case .bootloaderReady, .awaitingConfirmation: position = 2
        case .installing: position = 3
        case .waitingForReconnect: position = 4
        case .verifying: position = 5
        case .complete: position = 6
        default: position = -1
        }
        return [("Get Ready", 0), ("Bootloader", 1), ("Confirm", 2), ("Install", 3), ("Reconnect", 4), ("Verify", 5)].map { label, step in
            let state = position > step ? "Complete" : position == step ? "In progress" : "Pending"
            return (label, state)
        }
    }
}
