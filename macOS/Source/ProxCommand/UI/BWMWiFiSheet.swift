import SwiftUI

struct BWMWiFiSheet: View {
    @Bindable var controller: BWMController
    @Environment(\.dismiss) private var dismiss
    @State private var ssid = ""
    @State private var password = ""
    @State private var confirmStop = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Set Up BWM Wi-Fi").font(.headline)
            Text("Connect the PM5 over BLE or USB first, then enter the network details.")
                .foregroundStyle(TerminalTheme.secondary)
            TextField("Network name", text: $ssid)
            SecureField("Password", text: $password)
            HStack {
                Button("Join Wi-Fi") {
                    let config = BWMWiFiConfiguration(ssid: ssid, password: password, port: 7777, hostname: "")
                    password = ""
                    Task { await controller.join(config) }
                }.disabled(!controller.canControl || ssid.isEmpty)
                Button("Refresh Status") { Task { await controller.run(.wifiStatus) } }.disabled(!controller.canControl)
            }
            Text("Wi-Fi: " + controller.wifi.state.rawValue)
            if let ip = controller.wifi.ip {
                Text("BWM address: " + ip).textSelection(.enabled)
                Button("Connect over Wi-Fi") { controller.connection?.switchToWiFi(); dismiss() }
                    .disabled(!controller.canControl || controller.wifi.state != .connected || controller.wifiUID != controller.connection?.deviceProfile?.hardware.uniqueIdentifier)
            }
            Button("Stop Wi-Fi…") { confirmStop = true }.disabled(!controller.canControl)
            if let message = controller.message { Text(message).foregroundStyle(TerminalTheme.orange) }
            Button("Done") { password = ""; dismiss() }.keyboardShortcut(.cancelAction)
        }
        .padding(24).frame(width: 440)
        .alert("Stop Wi-Fi?", isPresented: $confirmStop) {
            Button("Cancel", role: .cancel) { }
            Button("Stop Wi-Fi") { Task { await controller.run(.wifiStop) } }
        } message: { Text("This turns off the PM5 Wi-Fi connection. Reconnect using USB or Bluetooth.") }
        .onDisappear { password = "" }
    }
}
