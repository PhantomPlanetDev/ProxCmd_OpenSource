import SwiftUI

struct FirmwareView: View {
    let connection: ConnectionModel
    let update: FirmwareUpdateController
    @Bindable var restore: FirmwareRestoreModel
    @AppStorage("firmwareManagerTarget") private var firmwareTarget = FirmwareManagerTarget.pm5
    @State private var showingGuide = false
    @State private var showingDeleteConfirmation = false
    @State private var deleteError: String?
    @State private var showsBWMHelp = false
    private var sources: PM5SourceSelection { update.sourceSelection }

    private var managerFamily: PhysicalDeviceFamily { firmwareTarget.family }
    private var profile: DeviceProfile? {
        guard connection.operationProfile?.family == managerFamily else { return nil }
        return connection.deviceProfile
    }
    private var canPrepare: Bool {
        managerFamily == .proxmark5 && update.canStart && !connection.firmwareOperationActive && selectedTarget != nil
    }
    private var developmentCandidate: PM5DevelopmentCandidate? {
        sources.channel == .development && sources.version == .latestDevelopment ? update.developmentCandidate : nil
    }
    private var downloaded: Bool {
        guard let selectedTarget else { return false }
        return (try? FirmwareRuntimeStore.applicationSupport.retained(set: selectedTarget.set)) != nil
    }
    private var components: [DeviceFirmwareComponentStatus] {
        DeviceFirmwareComponents.statuses(profile: profile, target: selectedTarget?.set.release,
                                          downloaded: downloaded,
                                          clientReady: update.clientStatus.validatedForInstall,
                                          canOperate: canChooseAction)
    }
    private var selectedTarget: FirmwareInstallTarget? {
        sources.target(latest: update.developmentCandidate)
    }
    private var downloadedCandidate: ApprovedPM5Firmware? {
        guard downloaded, case .restore(let candidate, _) = selectedTarget else { return nil }
        return candidate
    }
    private var canChooseAction: Bool {
        (update.canStart || update.workflow.phase == .ready) &&
        connection.canExecute && profile?.isFirmwareManagementEligible == true &&
        profile?.connection.transport == .usb && selectedTarget != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Firmware Target", selection: $firmwareTarget) {
                ForEach(FirmwareManagerTarget.allCases) { Text($0.title).tag($0) }
            }
            .disabled(update.isWorking || connection.firmwareOperationActive)
            Text("Connected Device: " + (connection.connectedDeviceName ?? "None"))
                .foregroundStyle(TerminalTheme.secondary)
            if managerFamily == .proxmark5 {
                PM5FirmwareSourcePicker(selection: sources, update: update, prepared: downloaded, family: managerFamily)
                clientPanel
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("MAIN FIRMWARE (" + firmwareTarget.rawValue + ")").foregroundStyle(TerminalTheme.orange)
                            Spacer()
                            FirmwareInstructionsButton(instructions: FirmwareInstructionCatalog.main)
                        }
                        Text(FirmwareInstructionCatalog.main.purpose).foregroundStyle(TerminalTheme.secondary)
                        if PM5SourceSelection.showsBWMOption(family: managerFamily, channel: sources.channel) {
                            HStack(spacing: 8) {
                                Toggle(PM5SourceSelection.bwmLabel, isOn: Binding(get: { sources.includeBWM }, set: { sources.setIncludeBWM($0) }))
                                    .toggleStyle(.checkbox)
                                    .disabled(!update.canStart || update.isRefreshingDevelopment)
                                Button { showsBWMHelp = true } label: { Image(systemName: "info.circle") }
                                    .buttonStyle(.plain)
                                    .help(PM5SourceSelection.bwmHelp)
                                    .accessibilityLabel("About Include BWM Support")
                                    .popover(isPresented: $showsBWMHelp) {
                                        FieldHelpPopover(title: PM5SourceSelection.bwmLabel, detail: PM5SourceSelection.bwmHelp)
                                    }
                            }
                        }
                        value("Installed", profile.map { PM5InstalledFirmwareIdentity(profile: $0).displayVersion } ?? update.installedVersion.map { FirmwareIdentityPresentation(raw: $0).displayName } ?? "Connect a PM5 to check")
                        if let revision = connection.firmwareCapabilitiesVersion { value("Revision", "r\(revision)") }
                        value("Channel", sources.channel.rawValue)
                        if selectedTarget != nil {
                            value("BWM Support", sources.includeBWM ? "Included" : "Not Included")
                        }
                        operationPanel
                    }
                    .firmwarePanel()
            } else {
                clientPanel
                otherDevicePanel
            }
            componentSummary
            if managerFamily == .proxmark5 {
                BWMView(controller: connection.bwm, firmware: true)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("WIRELESS MODULE / BWM").foregroundStyle(TerminalTheme.orange)
                    Text("BWM firmware is for Proxmark5 only.").foregroundStyle(TerminalTheme.secondary)
                }.firmwarePanel()
            }
        }
        .sheet(isPresented: $showingGuide) {
            FirmwareGuideView(connection: connection, update: update)
        }
        .sheet(isPresented: $showingDeleteConfirmation) {
            deleteConfirmation
        }
        .onChange(of: connection.operationProfile?.family, initial: true) { _, family in
            guard let family, !update.isWorking, !connection.firmwareOperationActive else { return }
            firmwareTarget = firmwareTarget.following(family)
        }
        .onChange(of: connection.bwm.status, initial: true) { _, _ in applyBWMDefault() }
        .onChange(of: connection.bwm.isCurrent) { _, _ in applyBWMDefault() }
        .onChange(of: profile?.hardware.isProxmark5) { _, _ in applyBWMDefault() }
        .onChange(of: selectedTarget) { _, target in
            if let target { update.selectTarget(target) }
            else { update.leaveDevelopmentMode() }
        }
    }

    private func applyBWMDefault() {
        guard update.canStart else { return }
        sources.updateBWMDefault(isPM5: profile?.hardware.isProxmark5 == true,
            status: connection.bwm.isCurrent ? connection.bwm.status : nil)
    }

    private var otherDevicePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("MAIN FIRMWARE")
                .foregroundStyle(TerminalTheme.green)
            Text(firmwareTarget.title)
            if let profile {
                Text("Installed: " + profile.publicFirmwareName)
            }
            if managerFamily == .iCopyX {
                FirmwareInstructionsButton(instructions: FirmwareInstructionCatalog.icopy)
            } else if managerFamily == .proxmark3 || managerFamily == .proxmark3Easy {
                FirmwareInstructionsButton(instructions: managerFamily == .proxmark3Easy ? FirmwareInstructionCatalog.pm3Easy : FirmwareInstructionCatalog.pm3)
            }
            Text("client: " + connection.clientIdentityDisplay)
                .foregroundStyle(TerminalTheme.secondary)
            Text("ProxCmd_ does not install firmware on this device yet.")
                .foregroundStyle(TerminalTheme.orange)
        }
        .firmwarePanel()
    }

    private var clientPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("CLIENT")
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(TerminalTheme.orange)
            Text("Runs on this Mac to install and verify the selected firmware. It is not flashed to the reader.")
                .foregroundStyle(TerminalTheme.secondary)
            value("Active", connection.clientIdentityDisplay)
            if connection.status == .connected && !connection.clientIdentityMismatch {
                Label("Active Client", systemImage: "checkmark.circle")
            }
            if let revision = connection.activeClientCapabilitiesVersion { value("Revision", "r\(revision)") }
            if managerFamily != .proxmark5 {
                Text("Firmware preparation is not supported for this target.").foregroundStyle(TerminalTheme.secondary)
                Button("Prepare PM5 Client…") { firmwareTarget = .pm5 }
                    .disabled(!update.canStart)
            }
            if managerFamily == .proxmark5, selectedTarget != nil {
                if update.targetName != connection.clientIdentityDisplay { value("Available", FirmwareIdentityPresentation(raw: update.targetName).displayName) }
                Text("Selected source is pinned and verified during preparation.").foregroundStyle(TerminalTheme.secondary)
            }
            if update.isRefreshingDevelopment {
                ProgressView("Checking source…")
            } else if update.isPreparingClient {
                ProgressView("Preparing and verifying matching client…")
            } else if let clientError = update.clientError {
                Label("Client preparation failed", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(TerminalTheme.orange)
                Text(FirmwareWorkflowPresentation.conciseReason(clientError))
            } else if selectedTarget != nil && update.clientStatus.validatedForInstall {
                Label("Matching client ready", systemImage: "checkmark.circle")
            } else {
                Text("Not prepared").foregroundStyle(TerminalTheme.secondary)
            }
            if managerFamily == .proxmark5, let selectedTarget, !update.isPreparingClient {
                Button(update.clientError == nil ? "Prepare Client" : "Try Again") {
                    Task { await update.prepareClient(target: selectedTarget) }
                }
                .buttonStyle(ProxControlStyle(role: .secondary))
                .disabled(update.clientStatus.validatedForInstall || !update.canStart || update.isRefreshingDevelopment)
            } else if managerFamily == .proxmark5, selectedTarget == nil {
                Button(sources.channel == .stable ? "Prepare Development Client…" : "Check Latest Development") {
                    if sources.channel == .stable { sources.select(.development) }
                    else { Task { await update.refreshDevelopmentCandidate() } }
                }
                .buttonStyle(ProxControlStyle(role: .secondary))
                .disabled(!update.canStart || update.isRefreshingDevelopment)
            }
        }
        .firmwarePanel()
    }

    private var componentSummary: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("FIRST-TIME / RECOVERY SETUP").foregroundStyle(TerminalTheme.orange)
            FirmwareInstructionsButton(instructions: FirmwareSetupGuide.instructions(for: firmwareTarget),
                                       label: "First-Time Setup Instructions")
            Link(firmwareTarget == .icopy ? "Official iCopy-X Instructions ↗" : "Official RRG Instructions ↗", destination: FirmwareSetupGuide.officialURL(for: firmwareTarget))
            VStack(alignment: .leading, spacing: 8) {
                Text("BOOTROM").fontWeight(.semibold).foregroundStyle(TerminalTheme.orange)
                Text("First-time setup / recovery component. Normally left unchanged after initial setup.")
                Text("Installed: " + DeviceFirmwareComponents.cleanBootromVersion(profile?.firmware.bootromVersion))
                if profile == nil, managerFamily == .proxmark5 {
                    Text("Connect a PM5 to check Bootrom.").foregroundStyle(TerminalTheme.secondary)
                } else {
                    Text("Bootrom recovery instructions are available; managed installation is not available in ProxCmd_.")
                        .foregroundStyle(TerminalTheme.secondary)
                }
            }.firmwarePanel()
        }
    }

    private var operationPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let release = selectedTarget?.set.release { value("Available", FirmwareVersionLabel.release(release)) }
            if selectedTarget == nil {
                Text(sources.channel == .stable ? "No stable PM5 release available" : "Check Latest Development to choose the exact source for preparation.")
                    .foregroundStyle(TerminalTheme.secondary)
            } else if update.isWorking {
                ProgressView(update.workflow.phase == .preparing ? "Preparing and verifying Main Firmware…" : update.progress)
            } else if [.failed, .preparationFailed, .complete].contains(update.workflow.phase) {
                let presentation = FirmwareWorkflowPresentation(workflow: update.workflow)
                Text(presentation.title).fontWeight(.semibold)
                Text(presentation.message)
            } else {
                Text(downloaded ? "Prepared on this Mac" : "Not prepared")
                    .foregroundStyle(TerminalTheme.secondary)
            }
            if selectedTarget != nil {
                HStack {
                    if update.canRetryVerification {
                        Button("Retry Verification") {
                            showingGuide = true
                            Task { await update.verifyInstallation(connection: connection) }
                        }
                    } else if [.awaitingBootloader, .verifyingBootloader, .bootloaderReady, .awaitingConfirmation, .installing, .waitingForReconnect, .verifying].contains(update.workflow.phase) {
                        Button("Continue Update…") { showingGuide = true }
                    } else {
                        Button("Prepare Main Firmware") { choosePrimaryAction(openGuide: false) }
                            .disabled(!canPrepare || update.isRefreshingDevelopment)
                        Button("Update…") { choosePrimaryAction(openGuide: true) }
                            .disabled(!((update.workflow.phase == .ready && update.clientStatus.validatedForInstall && canChooseAction) || components.first?.canInstall == true))
                    }
                }
            }
            if downloadedCandidate != nil {
                Button("Delete Download") { showingDeleteConfirmation = true }
                    .disabled(update.isWorking)
                    .foregroundStyle(TerminalTheme.secondary)
            }
            if let deleteError { Text(deleteError).foregroundStyle(TerminalTheme.orange) }
            Text("Preparation changes files on this Mac only. Flash requires separate confirmation.")
                .foregroundStyle(TerminalTheme.secondary)
        }
        .font(.system(size: 12, design: .monospaced))
    }

    private var deleteConfirmation: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Delete " + (downloadedCandidate.map { FirmwareVersionLabel.release($0.set.release) } ?? "download") + "?")
                .font(.system(size: 14, weight: .bold, design: .monospaced))
            Text("The downloaded firmware files will be removed. You can download them again later.")
                .foregroundStyle(TerminalTheme.secondary)
            HStack(spacing: 12) {
                Button("Delete", role: .destructive) {
                    showingDeleteConfirmation = false
                    guard let downloadedCandidate else { return }
                    do {
                        let store = FirmwareRuntimeStore.applicationSupport
                        if let runtime = try store.retained(set: downloadedCandidate.set) {
                            let inUse = update.isUsingRuntime(downloadedCandidate.set) ||
                                connection.firmwareOperationActive || connection.isUsingClient(runtime.clientURL)
                            try store.delete(set: downloadedCandidate.set, confirmed: true, isInUse: inUse)
                        }
                        update.reset()
                        deleteError = nil
                    } catch {
                        deleteError = error.localizedDescription
                    }
                }
                Button("Cancel") { showingDeleteConfirmation = false }
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .foregroundStyle(TerminalTheme.green)
        .padding(22)
        .frame(width: 500)
        .background(TerminalTheme.background)
    }

    private func value(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 18) {
            Text(label.uppercased())
                .foregroundStyle(TerminalTheme.secondary)
                .frame(width: 150, alignment: .leading)
            Text(value).textSelection(.enabled)
        }
        .font(.system(size: 12, design: .monospaced))
    }

    private func choosePrimaryAction(openGuide: Bool) {
        guard let selectedTarget else { return }
        if update.workflow.phase == .ready {
            if openGuide { showingGuide = true }
            return
        }
        update.reset()
        update.selectTarget(selectedTarget)
        Task {
            await update.prepareSource(connection: connection, target: selectedTarget)
            if openGuide { showingGuide = true }
        }
    }
}

extension View {
    func firmwarePanel() -> some View {
        padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TerminalTheme.surface)
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(TerminalTheme.border) }
    }
}
