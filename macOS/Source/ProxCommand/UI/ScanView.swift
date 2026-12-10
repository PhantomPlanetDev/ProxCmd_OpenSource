import SwiftUI

struct ScanView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let connection: ConnectionModel
    let library: CardLibrary
    let keys: KeysLibrary
    let security: SecurityService
    var openSecurityTools: (() -> Void)? = nil
    @State private var showsRawOutput = false
    @State private var showsSaveCard = false
    @State private var requestsDump = false

    private var savableScan: ScanResult? {
        guard connection.operationProfile?.permits(.saveObservation) == true,
              let scan = connection.scanResult, scan.detection == .detected,
              scan.technology != nil, scan.primaryIdentifier != nil else { return nil }
        return scan
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                ScreenHeading("SCAN")
                HStack {
                    ForEach([DeviceCommand.hfSearch, .lfSearch]) { command in
                        Button { connection.execute(command) } label: {
                            Label(command.displayName, systemImage: "dot.radiowaves.left.and.right")
                                .symbolEffect(.pulse, options: .repeating,
                                              isActive: !reduceMotion && connection.activeCommand == command)
                        }
                            .buttonStyle(ProxControlStyle(role: .primary))
                            .disabled(!connection.canExecute)
                    }
                    Spacer()
                }
                if connection.activeCommand?.category == .scan || connection.operationReconnecting {
                    Label(connection.status == .disconnected ? "Connect a reader from Home to scan." : connection.scanStatus, systemImage: connection.activeCommand?.category == .scan ?
                          "dot.radiowaves.left.and.right" : "viewfinder")
                        .foregroundStyle(TerminalTheme.secondary)
                        .contentTransition(.opacity)
                        .animation(reduceMotion ? nil : MacPresentation.transition, value: connection.scanStatus)
                }
                if connection.canStopReadOperation {
                    Button("Stop Read") { _ = connection.cancelOperation() }
                        .buttonStyle(ProxControlStyle(role: .secondary))
                }
                if let reason = connection.scanUnavailableReason {
                    Text(reason).foregroundStyle(TerminalTheme.secondary)
                }
                if let error = connection.errorMessage {
                    Text(error).foregroundStyle(TerminalTheme.orange).textSelection(.enabled)
                }
                if connection.activeCommand?.category == .scan {
                    Button("Stop Scan") { _ = connection.cancelOperation() }
                        .buttonStyle(ProxControlStyle(role: .secondary))
                }
            }
            .font(.system(size: 12, design: .monospaced))
            .proxPanel()
            if connection.hidRead.result != nil || connection.hidRead.message != nil || connection.hidRead.isReading {
                HIDProxCardInfoView(state: connection.hidRead, scan: connection.scanResult,
                                    formFactorChoices: library.formFactorChoices) { name, formFactor, custom in
                    guard let scan = connection.scanResult, let information = connection.hidRead.result else {
                        throw CardLibraryError.incompleteIdentity
                    }
                    try library.save(name: name, formFactor: formFactor,
                                     customFormFactor: custom, scan: scan, information: information,
                                     profile: connection.deviceProfile)
                }
            } else if connection.basicRead.result != nil || connection.basicRead.message != nil {
                BasicCardInfoView(state: connection.basicRead, scan: connection.scanResult,
                                  formFactorChoices: library.formFactorChoices) { name, formFactor, customFormFactor in
                    guard let scan = connection.scanResult, let information = connection.basicRead.result else {
                        throw CardLibraryError.incompleteIdentity
                    }
                    try library.save(name: name, formFactor: formFactor,
                                     customFormFactor: customFormFactor,
                                     scan: scan, information: information, profile: connection.deviceProfile)
                }
            } else if connection.cardRead.result != nil || connection.cardRead.message != nil {
                IClassCardInfoView(state: connection.cardRead, scan: connection.scanResult,
                                   connection: connection,
                                   openSecurityTools: openSecurityTools,
                                   formFactorChoices: library.formFactorChoices, requestsDump: $requestsDump) { name, formFactor, customFormFactor, capture in
                    guard let scan = connection.scanResult, let information = connection.cardRead.result else {
                        throw CardLibraryError.incompleteIdentity
                    }
                    try library.save(name: name, formFactor: formFactor,
                                     customFormFactor: customFormFactor,
                                     scan: scan, information: information, profile: connection.deviceProfile,
                                     capture: capture)
                }
            } else {
                if let result = connection.scanResult {
                    ScanResultSummary(result: result, readCard: connection.readCard, canReadCard: connection.canReadCard)
                        .transition(.opacity)
                }
                if connection.scanResult?.technology == "iCLASS / PicoPass",
                   connection.operationProfile?.family == .proxmark5 {
                    Button("Save Dump") {
                        requestsDump = true
                        connection.readCard()
                    }
                    .buttonStyle(ProxControlStyle(role: .secondary))
                    .disabled(!connection.canReadCard)
                }
                if savableScan != nil {
                    Button("Save to Library") { showsSaveCard = true }
                        .buttonStyle(ProxControlStyle(role: .secondary))
                }
                if connection.scanResult != nil {
                    Button(showsRawOutput ? "Hide Raw Output" : "Show Raw Output") {
                        showsRawOutput.toggle()
                    }
                    .buttonStyle(ProxControlStyle(role: .secondary))
                }
                if showsRawOutput || (connection.scanResult == nil && !connection.scanOutput.isEmpty) {
                    OutputConsole(output: connection.scanResult?.rawOutput ?? connection.scanOutput,
                                  clear: connection.clearScanOutput,
                                  canClear: connection.activeCommand?.category != .scan)
                } else {
                    Spacer(minLength: 0)
                }
            }
        }
        .animation(reduceMotion ? nil : MacPresentation.transition, value: connection.scanResult != nil)
        .onChange(of: connection.activeCommand) { _, _ in
            showsRawOutput = false
            showsSaveCard = false
            if connection.activeCommand?.category == .scan { security.clearCurrentResult(); requestsDump = false }
        }
        .sheet(isPresented: $showsSaveCard) {
            if let scan = savableScan, let technology = scan.technology,
               let identifier = scan.primaryIdentifier {
                SaveCardView(technology: technology, identifier: identifier,
                             identifierLabel: scan.identifierLabel ?? "Identifier",
                             formFactorChoices: library.formFactorChoices) { name, formFactor, custom in
                    try library.save(name: name, formFactor: formFactor,
                                     customFormFactor: custom, scan: scan,
                                     profile: connection.deviceProfile)
                }
            }
        }
    }
}
