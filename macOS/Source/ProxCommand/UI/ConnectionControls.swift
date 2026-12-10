import SwiftUI

struct ConnectionControls: View {
    @Bindable var connection: ConnectionModel

    @State private var showingFailure = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("CONNECTION")
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
            Text((connection.wirelessPreparing ? "Connecting" : connection.status.rawValue) + " · " + (connection.connectedDeviceName ?? "No device"))
                .foregroundStyle(TerminalTheme.secondary)
            if let endpoint = connection.activeEndpoint {
                Text(endpoint.transport.rawValue + " · " + endpoint.address)
                    .foregroundStyle(TerminalTheme.secondary)
            }
            Picker("Reader", selection: $connection.selectedRoute) {
                Text(connection.status == .connecting ? "Identifying reader…" : "No Devices Detected").tag(nil as ConnectionClientRoute?)
                ForEach(ConnectionClientRoute.allCases, id: \.self) { route in
                    Text(route.displayName).tag(route as ConnectionClientRoute?)
                }
            }
            .frame(maxWidth: 300)
            .disabled(connection.isActive || connection.wirelessPreparing || connection.firmwareOperationActive)
            Picker("Connection", selection: $connection.selectedConnection) {
                Text("N/A").tag(nil as ConnectionTransport?)
                Text("USB").tag(ConnectionTransport.usb as ConnectionTransport?)
                Text("BLE").tag(ConnectionTransport.ble as ConnectionTransport?)
                Text("Wi-Fi").tag(ConnectionTransport.wifi as ConnectionTransport?)
            }
            .frame(maxWidth: 300)
            .disabled(connection.isActive || connection.wirelessPreparing || connection.firmwareOperationActive)
            if let percent = connection.bwm.batteryPercent {
                Label("Battery \(percent)%", systemImage: "battery.75percent")
            }
            if connection.selectedConnection == .ble {
                HStack {
                    Button(connection.bluetooth.isScanning ? "Scanning…" : connection.bluetooth.peripherals.isEmpty ? "Scan" : "Scan Again") {
                        connection.bluetooth.search()
                    }
                    .disabled(connection.bluetooth.isScanning || connection.isActive || connection.wirelessPreparing)
                    Picker("Bluetooth Device", selection: $connection.selectedPeripheral) {
                        Text("Select device").tag(nil as UUID?)
                        ForEach(connection.bluetooth.peripherals) { peripheral in
                            Text(connection.bluetoothDisplayName(peripheral)).tag(peripheral.id as UUID?)
                        }
                    }
                    .disabled(connection.isActive || connection.wirelessPreparing)
                }
                Text(connection.bluetooth.message).foregroundStyle(TerminalTheme.secondary)
            }
            if connection.selectedConnection == .wifi {
                Text("Connect to a BWM Already on Wi-Fi")
                    .foregroundStyle(TerminalTheme.orange)
                TextField("BWM IP address or hostname", text: $connection.wifiAddress)
                    .frame(maxWidth: 300)
                    .disabled(connection.isActive || connection.wirelessPreparing)
                if !connection.recentWiFiHosts.isEmpty {
                    Picker("Recent BWM", selection: Binding(
                        get: { connection.recentWiFiHosts.contains(connection.wifiAddress) ? connection.wifiAddress : "" },
                        set: { connection.selectRecentWiFiHost($0) }
                    )) {
                        Text("Choose a recent address").tag("")
                        ForEach(connection.recentWiFiHosts, id: \.self) { host in Text(host).tag(host) }
                    }
                    .frame(maxWidth: 300)
                    .disabled(connection.isActive || connection.wirelessPreparing)
                }
                Text("Connect to an already configured PM5. This does not change its Wi-Fi settings.")
                    .foregroundStyle(TerminalTheme.secondary)
            }
            HStack(spacing: 10) {
                if connection.selectedTransport == .usb {
                Picker("Port", selection: $connection.selectedAddress) {
                    Text(connection.endpoints.isEmpty ? "No USB devices" : "Select port").tag("")
                    ForEach(connection.endpoints, id: \.self) { endpoint in
                        Text(endpoint.address + (endpoint.address == connection.activeEndpoint?.address ? " · Active" : ""))
                            .tag(endpoint.address)
                    }
                }
                .accessibilityIdentifier("connectionPortPicker")
                .frame(maxWidth: 300)
                .disabled(connection.firmwareOperationActive || connection.emulationState != .idle || connection.activeCommand != nil)
                Button("Refresh") { connection.refreshEndpoints() }
                    .buttonStyle(ProxControlStyle(role: .secondary))
                    .disabled(connection.firmwareOperationActive)
                }
                if connection.selectedTransport == .usb && connection.isActive && connection.activeEndpoint?.address != connection.selectedAddress {
                    Button("Switch") { connection.switchEndpoint() }
                        .buttonStyle(ProxControlStyle(role: .secondary))
                        .disabled(!connection.canSwitchEndpoint)
                }
                if connection.wirelessPreparing {
                    Button("Cancel") { connection.disconnect() }
                }
                Button(connection.intentionalDisconnecting ? "Disconnecting…" : connection.isActive ? "Disconnect" : "Connect") {
                    if connection.isActive { Task { await connection.disconnectIntentionally() } }
                    else { connection.connect() }
                }
                .buttonStyle(ProxControlStyle(role: connection.isActive ? .selected : .primary))
                .disabled(connection.intentionalDisconnecting || (!connection.isActive && !connection.canConnect) || connection.bwm.update.phase == .uploading || connection.bwm.update.phase == .rebooting)
            }
            if let error = connection.errorMessage {
                Text(error)
                    .foregroundStyle(TerminalTheme.orange)
                    .textSelection(.enabled)
                if connection.connectionFailure != nil {
                    Button("Show Raw Output") { showingFailure = true }
                }
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TerminalTheme.surface)
        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(TerminalTheme.border) }
        .sheet(isPresented: $showingFailure) {
            if let evidence = connection.connectionFailure { ConnectionFailureSheet(evidence: evidence) }
        }
    }

}
