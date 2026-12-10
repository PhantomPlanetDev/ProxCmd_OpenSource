import SwiftUI

struct PM5FirmwareSourcePicker: View {
    @Bindable var selection: PM5SourceSelection
    let update: FirmwareUpdateController
    let prepared: Bool
    let family: PhysicalDeviceFamily?

    private var target: FirmwareInstallTarget? { selection.target(latest: update.developmentCandidate) }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("MAIN FIRMWARE SOURCE").foregroundStyle(TerminalTheme.orange)
            Picker("Release", selection: Binding(get: { selection.channel }, set: { selection.select($0) })) {
                ForEach(PM5ReleaseChannel.allCases) { channel in Text(channel.rawValue).tag(channel) }
            }.disabled(!update.canStart || update.isRefreshingDevelopment)
            if selection.channel == .stable {
                Text("RRG has not yet published a dedicated stable PM5 firmware release.")
                    .foregroundStyle(TerminalTheme.secondary)
            } else {
                Picker("Source Version", selection: $selection.version) {
                    ForEach(PM5SourceVersion.allCases) { version in Text(version.rawValue).tag(version) }
                }.disabled(!update.canStart || update.isRefreshingDevelopment)
                if selection.version == .latestDevelopment {
                    Button(update.isRefreshingDevelopment ? "Checking for Updates…" : "Check Latest Development") {
                        Task { await update.refreshDevelopmentCandidate() }
                    }.disabled(!update.canStart || update.isRefreshingDevelopment)
                    if let error = update.developmentError {
                        Text("Source check failed: " + FirmwareWorkflowPresentation.conciseReason(error)).foregroundStyle(TerminalTheme.orange)
                    }
                } else {
                    Text("Uses the official RRG Frosty Lemon v4.23346 source and builds it for the Proxmark5 target. Frosty Lemon was not published as a dedicated PM5 release.")
                        .foregroundStyle(TerminalTheme.secondary)
                }
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                    row("Source", "RRG")
                    row("Channel", "Development")
                    if let target { row("Resolved Revision", String(target.source.revision.prefix(12))) }
                }

            }
        }
        .font(.system(size: 12, design: .monospaced))
        .firmwarePanel()
        .sheet(isPresented: Binding(get: { selection.consentPending }, set: { if !$0 { selection.cancel() } })) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Development Firmware").font(.headline)
                Text("RRG has not yet published a dedicated stable PM5 firmware release. Development mode lets ProxCmd_ build PM5 firmware from official RRG source using RRG's PM5 build target.\n\nYou can use the known Frosty Lemon source or the latest development source. These builds are not dedicated PM5 releases.")
                Toggle("I understand and approve downloading official RRG source from GitHub to build PM5 firmware.", isOn: $selection.consentChecked)
                    .toggleStyle(.checkbox)
                HStack {
                    Button("Cancel", role: .cancel) { selection.cancel() }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Continue") { selection.approve() }.disabled(!selection.consentChecked)
                }
            }.padding(24).frame(width: 510)
        }
    }

    private func row(_ name: String, _ value: String) -> some View {
        GridRow { Text(name).foregroundStyle(TerminalTheme.secondary); Text(value) }
    }
}
