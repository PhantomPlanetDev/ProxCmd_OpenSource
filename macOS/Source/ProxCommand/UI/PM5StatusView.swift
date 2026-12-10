import SwiftUI

struct PM5StatusView: View {
    let profile: DeviceProfile
    let status: PM5Status
    let activeClientCommit: String?
    let verifiedClient: PackagedClientIdentity?

    let clientCapabilitiesVersion: Int?
    let firmwareCapabilitiesVersion: Int?
    let rawOutput: String
    @State private var showsRawOutput = false

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            statusRow("ACTIVE CLIENT", verifiedClient?.compactName ?? profile.firmware.clientVersion.map { FirmwareIdentityPresentation(raw: $0).displayName } ?? "Unverified",
                      status.clientFreshness == .latest ? "Up to Date" : status.clientFreshness == .older ? "Newer available" : "")
            statusRow("DEVICE FIRMWARE", verifiedClient.flatMap {
                profile.firmware.version == $0.version ? $0.release + " · " + $0.version : nil
            } ?? PM5InstalledFirmwareIdentity(profile: profile).displayVersion,
                      PM5InstalledFirmwareIdentity(profile: profile).channel.rawValue)
            VStack(alignment: .leading, spacing: 6) {
            if let clientCapabilitiesVersion {
                statusRow("CLIENT REVISION", "r\(clientCapabilitiesVersion)", "Capabilities Version")
            }
            if let verifiedClient, profile.firmware.version == verifiedClient.version {
                Text("RRG Release · " + verifiedClient.release)
                    .foregroundStyle(TerminalTheme.orange)
            }
            HStack(spacing: 18) {
                statusCell("PAIRING", status.pairing.rawValue, emphasized: false)
                statusCell("PROTOCOL", status.protocolState.rawValue,
                           emphasized: status.protocolState == .mismatch)
                statusCell("APPROVED UPDATE", status.approvedUpdateAvailable ? "Available" : "None approved",
                           emphasized: false)
            }

            if let firmwareCapabilitiesVersion {
                statusRow("FIRMWARE REVISION", "r\(firmwareCapabilitiesVersion)", "Capabilities Version")
            }
            Button(showsRawOutput ? "Hide Raw Output" : "Show Raw Output") { showsRawOutput.toggle() }
                .buttonStyle(TerminalButtonStyle())
            if showsRawOutput { Text(rawOutput).textSelection(.enabled) }
                }
                .textSelection(.enabled)
                .foregroundStyle(TerminalTheme.secondary)
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TerminalTheme.surface)
        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(TerminalTheme.border) }
    }

    private func armSourceChecksum(in raw: String?) -> String? {
        guard let raw else { return nil }
        return raw.split(whereSeparator: \.isWhitespace).last.flatMap { token in
            token.count == 9 && token.allSatisfy(\.isHexDigit) ? String(token) : nil
        }
    }

    private func statusRow(_ title: String, _ value: String, _ detail: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title).foregroundStyle(TerminalTheme.orange).frame(width: 145, alignment: .leading)
                Text(value).textSelection(.enabled)
                Spacer(minLength: 8)
                Text(detail).foregroundStyle(TerminalTheme.secondary)
            }
            .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).foregroundStyle(TerminalTheme.orange)
                Text(value).textSelection(.enabled)
                Text(detail).foregroundStyle(TerminalTheme.secondary)
            }
        }
    }

    private func statusCell(_ title: String, _ value: String, emphasized: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).foregroundStyle(TerminalTheme.secondary)
            Text(value).foregroundStyle(emphasized ? TerminalTheme.orange : TerminalTheme.green)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
