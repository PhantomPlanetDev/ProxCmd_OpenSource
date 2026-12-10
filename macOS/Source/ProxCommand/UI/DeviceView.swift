import SwiftUI

struct DeviceView: View {
    let connection: ConnectionModel
    let firmwareUpdate: FirmwareUpdateController
    let firmwareRestore: FirmwareRestoreModel
    let deviceHistory: DeviceHistory
    @State private var page = DevicePage.details

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                heading
                if page == .firmware {
                    FirmwareView(connection: connection, update: firmwareUpdate, restore: firmwareRestore)
                } else if let profile = connection.deviceProfile {
                    hardware(profile.hardware)
                    firmware(profile)
                    connectionDetails(profile.connection)
                    if profile.hardware.isProxmark5 { BWMView(controller: connection.bwm, firmware: false) }
                } else {
                    unavailable
                    VStack(alignment: .leading, spacing: 10) {
                        sectionTitle("CLIENT")
                        Text(connection.clientIdentityDisplay).textSelection(.enabled)
                        if let client = connection.verifiedPackagedClient {
                            fields([("Capabilities Version", String(client.capabilitiesVersion)),
                                    ("Revision", "r\(client.capabilitiesVersion)")])
                        }
                    }
                    .devicePanel()
                }
                if page == .details && !deviceHistory.devices.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        sectionTitle("KNOWN DEVICES")
                        ForEach(deviceHistory.devices) { device in
                            DeviceNameRow(device: device, history: deviceHistory)
                        }
                    }
                    .devicePanel()
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button { connection.refreshDevice() } label: {
                    Label("Refresh Device Info", systemImage: "arrow.clockwise")
                }
                .disabled(!connection.canExecute)
            }
            .sharedBackgroundVisibility(.hidden)
        }
    }

    private var heading: some View {
        HStack {
            ScreenHeading("DEVICE")
            Button("Details") { page = .details }
                .buttonStyle(TerminalButtonStyle(accented: page == .details))
                .accessibilityAddTraits(page == .details ? .isSelected : [])
            Button("Firmware") { page = .firmware }
                .buttonStyle(TerminalButtonStyle(accented: page == .firmware))
                .accessibilityAddTraits(page == .firmware ? .isSelected : [])
            Spacer()

        }
    }

    private var unavailable: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(connection.status.rawValue.uppercased())
                .font(.system(size: 16, weight: .bold, design: .monospaced))
            Text(connection.protocolMismatchDetected ? "Client and firmware capabilities do not match." :
                 connection.status == .connecting ? "Identifying connected hardware…" : "Connect a supported device to view details.")
                .foregroundStyle(TerminalTheme.secondary)
        }
        .devicePanel()
    }

    private func hardware(_ hardware: DeviceHardwareIdentity) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("HARDWARE")
            Text(hardware.displayName)
                .font(.system(size: 20, weight: .bold, design: .monospaced))
            fields([
                ("Family", hardware.family.rawValue),
                ("Variant", hardware.variant),
                ("MCU", hardware.microcontroller),
                ("Program memory", hardware.flash),
                ("External flash", hardware.externalFlash),
                ("FPGA", hardware.fpga)
            ])
        }
        .devicePanel()
    }

    @ViewBuilder
    private func firmware(_ profile: DeviceProfile) -> some View {
        if profile.hardware.isProxmark5 {
            PM5StatusView(profile: profile,
                          status: PM5Status.evaluate(profile: profile,
                              clientSourceCommit: firmwareUpdate.activeClientSourceCommit(connection: connection),
                              latestUpstreamCommit: firmwareUpdate.developmentCandidate?.fullCommit,
                              latestUpstreamDescription: firmwareUpdate.developmentCandidate?.parsedDescription,
                              protocolMismatch: connection.protocolMismatchDetected),
                          activeClientCommit: firmwareUpdate.activeClientSourceCommit(connection: connection),
                          verifiedClient: connection.verifiedPackagedClient,
                          clientCapabilitiesVersion: connection.activeClientCapabilitiesVersion,
                          firmwareCapabilitiesVersion: connection.firmwareCapabilitiesVersion,
                          rawOutput: connection.deviceOutput)
        } else {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("FIRMWARE")
            Text(profile.publicFirmwareName)
                .font(.system(size: 16, weight: .semibold, design: .monospaced))
            if let verifiedClient = connection.verifiedPackagedClient {
                fields([("Client", verifiedClient.compactName),
                        ("Capabilities Version", String(verifiedClient.capabilitiesVersion))])
            }
            if profile.hardware.family == .iCopyX {
                Text("iCopy-X OS version is not reported in PC Mode.")
                    .foregroundStyle(TerminalTheme.secondary)
            }
            fields([
                    ("Client-reported model", profile.hardware.reportedFirmwareModel),
                    ("Raw OS build", profile.firmware.rawBuildString),
                    ("Client source revision", connection.verifiedPackagedClient?.sourceRevision)
                ])
        }
        .devicePanel()
        }
    }

    private func connectionDetails(_ details: DeviceConnectionIdentity) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("CONNECTION")
            fields([
                ("State", details.state.rawValue),
                ("Transport", details.transport.rawValue),
                ("Endpoint", details.endpoint)
            ])
        }
        .devicePanel()
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .bold, design: .monospaced))
            .foregroundStyle(TerminalTheme.orange)
    }

    private func fields(_ values: [(String, String?)]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 7) {
            ForEach(Array(values.compactMap { label, value in value.map { (label, $0) } }.enumerated()), id: \.offset) { _, value in
                GridRow {
                    Text(value.0.uppercased())
                        .foregroundStyle(TerminalTheme.secondary)
                    Text(value.1).textSelection(.enabled)
                }
            }
        }
        .font(.system(size: 12, design: .monospaced))
    }
}

private struct DeviceNameRow: View {
    let device: SavedDevice
    let history: DeviceHistory
    @State private var name = ""

    var body: some View {
        HStack(spacing: 10) {
            Text(device.model).foregroundStyle(TerminalTheme.secondary)
            TextField("Device name", text: $name)
                .frame(maxWidth: 260)
            Button("Save Name") {
                _ = history.rename(id: device.id, to: name)
            }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name == device.displayName)
        }
        .font(.system(size: 12, design: .monospaced))
        .onAppear { name = device.displayName }
        .onChange(of: device.displayName) { _, value in name = value }
    }
}

private enum DevicePage {
    case details
    case firmware
}

private extension View {
    func devicePanel() -> some View {
        padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TerminalTheme.surface)
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(TerminalTheme.border) }
    }
}
