import SwiftUI

struct BWMView: View {
    @Bindable var controller: BWMController
    let firmware: Bool
    @State private var showsRawOutput = false
    @State private var showWiFi = false
    @State private var showSettings = false
    @State private var name = ""
    @State private var passkey = ""
    @State private var pending: BWMCommand?
    @State private var confirmation = ""
    @State private var showConfirmation = false
    @State private var showDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(firmware ? "WIRELESS MODULE / BWM" : "BATTERY / WIRELESS")
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(TerminalTheme.orange)
            if firmware {
                Text(FirmwareInstructionCatalog.bwm.purpose)
                FirmwareInstructionsButton(instructions: FirmwareInstructionCatalog.bwm)
            }
            Text("Main Firmware supports BWM: " + (controller.isCurrent ? controller.status.hostSupport.rawValue : "Not checked"))
            Text("Module: " + (controller.isCurrent ? controller.status.moduleDescription : "Not checked"))
                .foregroundStyle(TerminalTheme.secondary)
            if let version = controller.status.firmware, controller.isCurrent { Text("Installed BWM: " + version) }
            if let percent = controller.batteryPercent {
                Label("\(percent)%", systemImage: percent >= 50 ? "battery.75percent" : "battery.25percent")
            }
            if controller.isCurrent, let enabled = controller.status.chargingEnabled {
                Text((enabled ? controller.status.fields["Charge status"]?.hasPrefix("charging,") == true ? "Charging" : "Charging Enabled" : "Charging Paused") + " · last checked")
            }
            if controller.chargerVerified, let charging = controller.connection?.usbCharging, let message = charging.message {
                Text(message).foregroundStyle(TerminalTheme.orange)
            }
            Button("Refresh") { Task { await controller.refresh() } }
                .disabled(controller.working || controller.connection?.canExecute != true)
            if firmware { firmwareControls } else { connectionControls }
            if let message = controller.message { Text(message).foregroundStyle(TerminalTheme.orange).textSelection(.enabled) }
            if !firmware {
                ForEach(controller.status.fields.keys.sorted(), id: \.self) { key in
                    Text((key == "Temp (gauge)" ? "Battery Temperature" : key) + ": " + (controller.status.fields[key] ?? ""))
                }
                Button(showsRawOutput ? "Hide Raw Output" : "Show Raw Output") { showsRawOutput.toggle() }
                if showsRawOutput {
                    RawOutputView(output: BWMOutputParser.redacted(controller.diagnostics))
                    if let charging = controller.connection?.usbCharging {
                        RawOutputView(output: BWMOutputParser.redacted(charging.diagnostics.joined(separator: "\n")))
                    }
                }
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .buttonStyle(ProxControlStyle(role: .secondary))
        .firmwarePanel()
        .task { if firmware { await controller.checkBuildTools() } }
        .sheet(isPresented: $showWiFi) { BWMWiFiSheet(controller: controller) }
        .alert("Confirm BWM change", isPresented: $showConfirmation) {
            Button("Cancel", role: .cancel) { pending = nil; passkey = "" }
            Button("Apply") {
                if let command = pending { pending = nil; passkey = ""; Task { await controller.run(command) } }
            }
        } message: { Text(confirmation) }
        .alert("Delete BWM download?", isPresented: $showDelete) {
            Button("Delete", role: .destructive) { controller.deleteDownload() }
            Button("Cancel", role: .cancel) { }
        } message: { Text("The application image will be removed from this Mac. Installed BWM firmware is unchanged.") }
        .sheet(isPresented: Binding(get: { controller.update.phase == .ready }, set: { if !$0 { controller.cancelUpdate() } })) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Install BWM Firmware").font(.headline)
                Text(controller.package?.provenance.image.version ?? "")
                Text("This updates the wireless module and restarts the PM5. Keep power connected. Bluetooth and Wi-Fi may disconnect temporarily; USB is recommended.")
                if controller.update.phase == .ready {
                    Label("Proxmark5 identity verified", systemImage: "checkmark.circle")
                    Label("BWM-capable Main Firmware and responding module", systemImage: "checkmark.circle")
                    Label("Battery charge at least 50%", systemImage: "checkmark.circle")
                    Label("Official ESP32-C2 image and integrity verified", systemImage: "checkmark.circle")
                    Label("No conflicting operation", systemImage: "checkmark.circle")
                }
                Text("These checks run again before upload.")
                FirmwareInstructionsButton(instructions: FirmwareInstructionCatalog.bwm)
                HStack {
                    Button("Cancel", role: .cancel) { controller.cancelUpdate() }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Install BWM Firmware") { Task { await controller.confirmUpdate() } }
                        .disabled(controller.working)
                }
            }.padding(24).frame(width: 480)
        }
    }

    private var connectionControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button("Configure Wi-Fi") { showWiFi = true }.disabled(!controller.canControl)
                Button("BWM Bluetooth Settings") { showSettings.toggle(); if showSettings { Task { await controller.run(.bleStatus) } } }
                    .disabled(!controller.canControl)
            }
            if showSettings {
                ForEach(controller.bleFields.keys.sorted(), id: \.self) { key in Text((key == "Temp (gauge)" ? "Battery Temperature" : key) + ": " + (controller.bleFields[key] ?? "")) }
                HStack {
                    TextField("Bluetooth name", text: $name).frame(maxWidth: 230)
                    Button("Set Name") { confirm(.name(name), "This changes the advertised name and restarts the PM5. Reconnect afterward.") }
                        .disabled(name.isEmpty || !controller.canControl)
                }
                if controller.supportsBLEEnable {
                    HStack {
                        Button("Enable Bluetooth") { confirm(.bleEnabled(true), "Enable the BWM Bluetooth radio?") }
                        Button("Disable Bluetooth") { confirm(.bleEnabled(false), "This disables Bluetooth and drops a Bluetooth connection. USB or Wi-Fi is needed to enable it again.") }
                    }.disabled(!controller.canControl)
                }
                if controller.supportsBLESettings {
                    HStack {
                        SecureField("Six-digit passkey", text: $passkey).frame(maxWidth: 200)
                        Button("Require Pairing") { confirm(.pairing(true, passkey), "Require pairing with this passkey? The Bluetooth link will restart.") }
                            .disabled(passkey.count != 6 || !controller.canControl)
                        Button("Forget Paired Devices") { confirm(.forgetBonds, "Forget all paired Bluetooth devices? Each device will need to pair again.") }
                            .disabled(!controller.canControl)
                    }
                }
                if controller.status.fields["BWM power save"] != nil {
                    Button("Power Saving " + (controller.status.fields["BWM power save"] == "on" ? "Off" : "On")) {
                        confirm(.powerSave(controller.status.fields["BWM power save"] != "on"), "Change BWM power saving?")
                    }.disabled(!controller.canControl)
                }
            }

        }
    }

    private var firmwareControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let package = controller.package {
                Text("Prepared: " + package.provenance.image.version)
                Text(package.provenance.sourceDescription)
                Text("Revision: " + String(package.provenance.revision.prefix(12)))
                if controller.update.phase == .idle, controller.isCurrent,
                   controller.status.firmware == package.provenance.image.version {
                    Label("Up to Date", systemImage: "checkmark.circle")
                }
                HStack {
                    Button("Install BWM Firmware…") { Task { await controller.prepareUpdate() } }
                        .disabled(controller.installReason != nil || controller.reserved)
                    Button("Delete Download") { showDelete = true }.disabled(controller.reserved)
                }
                if !controller.reserved, let reason = controller.installReason { Text(reason).foregroundStyle(TerminalTheme.secondary) }
            }
            if !controller.buildToolsReady {
                Button("Download Build Tools") { Task { await controller.downloadBuildTools() } }
                    .disabled(controller.reserved)
                    .help("Download official ESP-IDF v5.5.2 and ESP32-C2 tools into ProxCmd_’s cache. No global shell changes.")
            }
            Button("Prepare Latest BWM Firmware") { Task { await controller.prepareFirmware() } }
                .disabled(controller.reserved)
            if controller.downloading {
                ProgressView(controller.preparationStatus)
            } else if controller.update.phase != .idle && controller.update.phase != .cancelled {
                if controller.update.phase == .uploading, let progress = controller.update.progress {
                    ProgressView(value: Double(progress), total: 100) {
                        Text("Uploading to Wireless Module · \(progress)%")
                    }
                    .accessibilityValue("\(progress) percent")
                } else if controller.working {
                    ProgressView(controller.update.phase.rawValue)
                } else {
                    Text(controller.update.phase.rawValue)
                }
                if controller.update.phase == .reconnecting || (controller.update.phase == .failure && controller.update.uploadAcknowledged) {
                    Button("Retry Verification") { Task { await controller.verifyUpdate() } }
                        .disabled(controller.connection?.canExecute != true || controller.working)
                }
            } else if controller.package == nil {
                Text(controller.preparationStatus).foregroundStyle(TerminalTheme.secondary)
            }
        }
    }

    private func confirm(_ command: BWMCommand, _ text: String) {
        pending = command; confirmation = text; showConfirmation = true
    }
}
