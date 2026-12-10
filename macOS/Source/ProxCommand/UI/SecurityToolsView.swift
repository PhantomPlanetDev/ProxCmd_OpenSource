import SwiftUI

struct SecurityToolsView: View {
    let connection: ConnectionModel
    let library: CardLibrary
    let keys: KeysLibrary
    let vault: KeyVault
    let security: SecurityService
    let access: ProtectedAccessService
    let openSection: (AppSection) -> Void

    private var context: SecurityToolsContext {
        SecurityToolsContext(scan: connection.scanResult, information: connection.cardRead.result,
                             readMessage: connection.cardRead.message)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ScreenHeading("SECURITY TOOLS")
                if connection.canStopReadOperation { Button("Stop Read") { _ = connection.cancelOperation() } }
                if connection.operationReconnecting { Text(connection.scanStatus).foregroundStyle(TerminalTheme.secondary) }
                if connection.readOnlyMode {
                    Label("Turn Read-Only Off to use Security Tools.", systemImage: "lock.fill")
                        .foregroundStyle(TerminalTheme.orange)
                } else {
                switch context {
                case .noCard:
                    Text("Scan a card or tag to see the security tools available for it.")
                        .foregroundStyle(TerminalTheme.secondary)
                    Button("Scan") { openSection(.scan) }
                case .unsupported:
                    Text("No guided security tools are available for this credential yet. Advanced Iceman commands remain available in Terminal.")
                        .foregroundStyle(TerminalTheme.secondary)
                    Button("Terminal") { openSection(.terminal) }
                case .needsRead, .ready:
                    VStack(alignment: .leading, spacing: 6) {
                        Text("CURRENT CREDENTIAL").foregroundStyle(TerminalTheme.secondary)
                        Text(connection.cardRead.result?.credential ?? "iCLASS / PicoPass")
                        if let csn = connection.scanResult?.primaryIdentifier { CopyableValue(value: csn, label: "CSN") }
                    }
                    if connection.status != .connected && !connection.operationReconnecting {
                        Text("Connect the reader and scan the current card again.")
                        Button("Home") { openSection(.home) }
                    } else if connection.operationProfile?.permits(.keys) != true {
                        Text("This reader does not support guided security tools.")
                    } else if context == .needsRead {
                        Text("Read this card to confirm its identity before checking keys.")
                        Button("Read Card") { connection.readCard() }
                            .disabled(!connection.canReadCard)
                        if let message = connection.cardRead.message { Text(message).foregroundStyle(TerminalTheme.orange) }
                    } else {
                        if !connection.canUseKeys && !connection.securityActive && !access.active {
                            Text("Finish the current operation, or reconnect the reader with a supported client and transport.")
                                .foregroundStyle(TerminalTheme.secondary)
                        }
                        if connection.deviceProfile?.capabilities.contains(.iclassKeyCheck) == true {
                            SecurityCheckView(connection: connection, library: library, keys: keys, security: security)
                        }
                        if connection.operationProfile?.permits(.protectedRead) == true {
                            ProtectedAccessPanel(connection: connection, vault: vault, access: access)
                        }
                        if connection.deviceProfile?.capabilities.contains(.iclassKeyCheck) != true &&
                            connection.operationProfile?.permits(.protectedRead) != true {
                            Text("This reader has no supported guided operations for this card.")
                        }
                    }
                }
                }
            }
            .font(.system(size: 12, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { keys.reload(); vault.reload(); security.vault.reload() }
        .onChange(of: security.matchedEntry?.id) { _, _ in vault.reload() }
    }
}
