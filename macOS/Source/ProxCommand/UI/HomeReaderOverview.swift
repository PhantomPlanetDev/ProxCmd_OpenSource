import SwiftUI

struct HomeReaderOverview: View {
    let connection: ConnectionModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var firmwareLabel: String? {
        guard let profile = connection.deviceProfile else { return nil }
        if let package = connection.verifiedPackagedClient,
           profile.firmware.version == package.version {
            return package.compactName
        }
        return profile.publicFirmwareName
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 9) {
                Text("CLIENT").foregroundStyle(TerminalTheme.orange)
                row("BUNDLED CLIENT", connection.clientIdentityDisplay)
                if connection.clientIdentityMismatch {
                    Text("Client identity mismatch. Check Device details.")
                        .foregroundStyle(TerminalTheme.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .proxPanel()
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 9) {
                    Image(systemName: connection.status == .connected ? "checkmark.circle.fill" : "antenna.radiowaves.left.and.right")
                        .foregroundStyle(connection.status == .connected ? TerminalTheme.green : TerminalTheme.orange)
                        .symbolEffect(.pulse, options: .repeating,
                                      isActive: !reduceMotion && connection.status == .connecting)
                    Text("READER").foregroundStyle(TerminalTheme.orange)
                }
                row("STATUS", connection.status.rawValue)
                row("DEVICE FIRMWARE", firmwareLabel ?? "Connect a reader to identify its firmware")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .proxPanel()
        }
        .font(.system(size: 12, design: .monospaced))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ title: String, _ value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title).foregroundStyle(TerminalTheme.orange).frame(width: 120, alignment: .leading)
                Text(value).lineLimit(2).textSelection(.enabled)
            }
            .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).foregroundStyle(TerminalTheme.orange)
                CopyableValue(value: value, label: title)
            }
        }
    }
}
