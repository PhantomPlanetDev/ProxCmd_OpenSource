import SwiftUI

struct ConnectionHeader: View {
    let connection: ConnectionModel
    let emulation: EmulationService
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geometry in
        HStack(spacing: 10) {
            Text("ProxCmd_")
                .font(.system(size: 18, weight: .semibold, design: .monospaced))
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 16)
            if connection.emulationState != .idle {
                EmulateSymbol().foregroundStyle(TerminalTheme.orange)
                Text(connection.emulationState == .active ? "Emulating \(emulation.activeCardName ?? "credential")" : connection.emulationState.displayName)
                    .foregroundStyle(TerminalTheme.orange)
                    .lineLimit(1)
                Button("Stop") { emulation.stop(connection: connection) }
                    .disabled(connection.emulationState == .stopping)
                Text("|").foregroundStyle(TerminalTheme.border)
            }
            Circle()
                .fill(connection.status == .connected ? (colorScheme == .light ? TerminalTheme.success : Color.green) : TerminalTheme.orange)
                .frame(width: 7, height: 7)
                .shadow(color: connection.status == .connected ? (colorScheme == .light ? TerminalTheme.success : .green).opacity(0.7) : TerminalTheme.orange.opacity(0.6), radius: 3)
            Text(connection.operationReconnecting ? connection.scanStatus : connection.status.rawValue)
            if geometry.size.width > 760, let endpoint = connection.activeEndpoint {
                Text("|").foregroundStyle(TerminalTheme.border)
                Text(endpoint.transport.rawValue)
            }
            if geometry.size.width > 520, let deviceName = connection.connectedDeviceName {
                Text("|").foregroundStyle(TerminalTheme.border)
                Text(deviceName)
            }
            if geometry.size.width > 620, let firmwareName = connection.connectedFirmwareName {
                Text("|").foregroundStyle(TerminalTheme.border)
                Text(firmwareName)
            }
            if geometry.size.width > 900, let revision = connection.verifiedPackagedClient?.capabilitiesVersion {
                Text("|").foregroundStyle(TerminalTheme.border)
                Text("r\(revision)").foregroundStyle(TerminalTheme.orange)
            }
        }
        .lineLimit(1)
        .font(.system(size: 12, design: .monospaced))
        .padding(.horizontal, 18)
        .frame(maxHeight: .infinity, alignment: .center)
        }
        .frame(height: 44)
        .background(TerminalTheme.header)
    }
}
