import SwiftUI

struct FirmwareGuideView: View {
    let connection: ConnectionModel
    let update: FirmwareUpdateController
    @Environment(\.dismiss) private var dismiss
    @State private var confirm = false

    private var phase: FirmwareUpdatePhase { update.workflow.phase }
    private var presentation: FirmwareWorkflowPresentation { FirmwareWorkflowPresentation(workflow: update.workflow) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Update Main Firmware").font(.headline)
                Spacer()
                FirmwareInstructionsButton(instructions: FirmwareInstructionCatalog.main)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(update.targetName).fontWeight(.semibold)
                    Text("Target: Proxmark5 · Channel: Development")
                    Text("BWM Support: " + (update.target.set.bwmHostBuild ? "Included" : "Not Included"))
                    content
                    Text("Source revision: " + String(update.target.source.revision.prefix(12)))
                        .foregroundStyle(TerminalTheme.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button(isFinished ? "Done" : "Cancel", role: isFinished ? nil : .cancel) {
                    if !isFinished { update.cancel(connection: connection) }
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(update.isWorking)
                Spacer()
            }
        }
        .padding(24).frame(width: 610, height: 570)
        .foregroundStyle(TerminalTheme.green).background(TerminalTheme.background)
        .interactiveDismissDisabled(update.isWorking)
        .confirmationDialog("Flash Main Firmware?", isPresented: $confirm) {
            Button("Flash Main Firmware") { Task { await update.install(connection: connection, confirmed: true) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Install " + update.targetName + " on the verified PM5? Only Main Firmware is written. The matching client runs on this Mac.") }
    }

    private var isFinished: Bool { [.complete, .failed, .preparationFailed, .cancelled].contains(phase) }

    @ViewBuilder private var content: some View {
        switch phase {
        case .ready:
            Text("1 · Get Ready").fontWeight(.semibold)
            Text(FirmwareInstructionCatalog.main.connection)
            Text("Disconnect other Proxmark readers. Keep the intended PM5 connected through verification.")
            Label("Main Firmware prepared", systemImage: "checkmark.circle")
            if update.clientStatus.validatedForInstall { Label("Matching client ready", systemImage: "checkmark.circle") }
            if connection.deviceProfile?.hardware.isProxmark5 == true { Label("Proxmark5 detected", systemImage: "checkmark.circle") }
            if connection.activeEndpoint?.transport == .usb { Label("Direct USB connected", systemImage: "checkmark.circle") }
            Button("Check Requirements and Continue") { update.continueToBootloader(connection: connection) }
                .disabled(!update.clientStatus.validatedForInstall || connection.activeEndpoint?.transport != .usb)
        case .awaitingBootloader:
            Text("2 · Enter Bootloader").fontWeight(.semibold)
            ForEach(FirmwareInstructionCatalog.main.physical, id: \.self) { Text($0) }
            Button("Check Bootloader") { Task { await update.checkBootloader(connection: connection) } }
        case .bootloaderReady, .awaitingConfirmation:
            Text("3 · Ready to Flash").fontWeight(.semibold)
            Text("Main Firmware: " + update.targetName)
            Text("Matching Client: " + update.clientStatus.version)
            Text("Proxmark5 · Direct USB")
            Text("The matching client runs on this Mac; it is not flashed to the PM5.")
            Label("Main Firmware verified", systemImage: "checkmark.circle")
            Label("Matching client ready", systemImage: "checkmark.circle")
            Label("PM5 USB identity and bootloader verified", systemImage: "checkmark.circle")
            Button("Flash Main Firmware…") { confirm = true }
                .disabled(phase != .awaitingConfirmation || !update.clientStatus.validatedForInstall)
        case .installing, .waitingForReconnect, .verifying, .verifyingBootloader, .preparing:
            ProgressView(phase == .waitingForReconnect || phase == .verifying ? update.progress : phase.rawValue)
            Text("Keep the PM5 connected.")
            ForEach(Array(presentation.stages.enumerated()), id: \.offset) { _, item in
                Label(item.0 + " · " + item.1, systemImage: item.1 == "Complete" ? "checkmark.circle" : item.1 == "In progress" ? "circle.inset.filled" : "circle")
            }
        case .complete, .failed, .preparationFailed:
            Text(presentation.title).fontWeight(.semibold)
            Text(presentation.message)
            if update.canRetryVerification {
                Button("Retry Verification") { Task { await update.verifyInstallation(connection: connection) } }
            }
        case .idle, .cancelled:
            Text("Update cancelled. No new installation was started.")
        }
    }
}
