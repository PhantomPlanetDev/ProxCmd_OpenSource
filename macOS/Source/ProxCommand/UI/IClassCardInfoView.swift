import SwiftUI
import UniformTypeIdentifiers

struct IClassCardInfoView: View {
    let state: IClassReadState
    let scan: ScanResult?
    let connection: ConnectionModel
    var openSecurityTools: (() -> Void)? = nil
    let formFactorChoices: [String]
    @Binding var requestsDump: Bool
    let saveCard: (String, String, String, DeepCapture?) throws -> Void
    @State private var showsRawOutput = false
    @State private var showsDetails = false
    @State private var showsSaveCard = false
    @State private var capture: DeepCapture?
    @State private var capturing = false
    @State private var captureMessage: String?
    @State private var showsCaptureOutput = false

    private var canSave: Bool {
        guard state.message == nil, let information = state.result else { return false }
        return scan?.detection == .detected && scan?.primaryIdentifier == information.csn
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("CARD INFORMATION").fontWeight(.semibold)
                if let message = state.message {
                    Text(message).foregroundStyle(TerminalTheme.orange)
                }
                if let info = state.result {
                    IClassInformationFields(information: info, showsDetails: $showsDetails)
                    CaptureDepthView(depth: CaptureDepth.current(scan: scan,
                        readSucceeded: canSave, capture: capture))
                    if canSave, DeepCaptureAvailability.canCapture(scan: scan, read: info,
                                                                   profile: connection.operationProfile) {
                        HStack {
                            Button("Capture More Data") { captureData(export: false) }
                            Button("Save Dump") {
                                if let data = capture?.imageData { exportDump(data) }
                                else { captureData(export: true) }
                            }
                        }
                        .buttonStyle(ProxControlStyle(role: .secondary))
                        .disabled(capturing || !connection.canExecute)
                    }
                    if capturing { ProgressView("Reading available blocks…") }
                    if let capture {
                        Text("\(capture.regions.count) blocks captured · \(capture.coverage.rawValue.lowercased()) coverage")
                            .foregroundStyle(TerminalTheme.green)
                    }
                    if let captureMessage {
                        Text(captureMessage).foregroundStyle(TerminalTheme.orange)
                    }
                    if canSave {
                        Button("Save to Library") { showsSaveCard = true }
                            .buttonStyle(TerminalButtonStyle(accented: true))
                    }
                    if canSave, let openSecurityTools {
                        Button("Check Keys", action: openSecurityTools)
                            .buttonStyle(TerminalButtonStyle())
                    }
                }
                Button(showsRawOutput ? "Hide Raw Output" : "Show Raw Output") {
                    showsRawOutput.toggle()
                }
                if showsRawOutput {
                    RawOutputView(output: state.result?.rawOutput ?? state.output)
                }
                if !connection.deepCaptureOutput.isEmpty {
                    Button(showsCaptureOutput ? "Hide Capture Output" : "Show Capture Output") {
                        showsCaptureOutput.toggle()
                    }
                    if showsCaptureOutput {
                        RawOutputView(output: connection.deepCaptureOutput)
                    }
                }
            }
            .font(.system(size: 12, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
        .background(TerminalTheme.surface)
        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(TerminalTheme.border) }
        .task(id: connection.activeCommand) {
            if requestsDump, connection.activeCommand == nil {
                requestsDump = false
                if canSave { captureData(export: true) }
            }
        }
        .onChange(of: state.result?.rawOutput) { _, _ in
            showsRawOutput = false
            capture = nil
            captureMessage = nil
            showsCaptureOutput = false
        }
        .onChange(of: scan?.primaryIdentifier) { _, _ in
            capture = nil
            captureMessage = nil
            showsCaptureOutput = false
        }
        .sheet(isPresented: $showsSaveCard) {
            if let information = state.result, let scan {
                SaveCardView(technology: information.technology ?? scan.technology ?? "iCLASS / PicoPass",
                             identifier: information.csn ?? scan.primaryIdentifier ?? "",
                             identifierLabel: "CSN",
                             formFactorChoices: formFactorChoices) { name, formFactor, custom in
                    try saveCard(name, formFactor, custom, capture)
                }
            }
        }
    }
    private func captureData(export: Bool) {
        capturing = true
        captureMessage = nil
        capture = nil
        Task {
            do {
                capture = try await connection.captureIClassData()
                if capture == nil { captureMessage = "Data could not be verified. Raw output is available." }
                else if capture?.coverage == .partial {
                    captureMessage = "Some blocks or authentication data remain unavailable. This is not a complete emulation image."
                }
                if export, let data = capture?.imageData { exportDump(data) }
            } catch { captureMessage = error.localizedDescription }
            capturing = false
        }
    }

    private func exportDump(_ data: Data) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.data]
        panel.nameFieldStringValue = "iclass-" + (state.result?.csn?.replacingOccurrences(of: " ", with: "") ?? "capture") +
            (capture?.coverage == .complete ? "-dump.bin" : "-partial.bin")
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        do { try data.write(to: destination, options: .atomic) }
        catch { captureMessage = error.localizedDescription }
    }

}

struct IClassInformationFields: View {
    let information: IClassCardInfo
    @Binding var showsDetails: Bool

    var body: some View {
        if let technology = information.technology {
            Text(technology).font(.system(size: 18, weight: .medium, design: .monospaced))
        }
        ViewThatFits(in: .horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                field("CSN", information.csn)
                field("Card type", information.cardType)
                field("Memory", information.memory)
                field("Application", information.applicationMode)
                field("Security", information.securityState)
                field("PM5 classification", information.credential)
            }
            .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 10) {
                stackedField("CSN", information.csn)
                stackedField("Card type", information.cardType)
                stackedField("Memory", information.memory)
                stackedField("Application", information.applicationMode)
                stackedField("Security", information.securityState)
                stackedField("PM5 classification", information.credential)
            }
        }
        DisclosureRow("Configuration details", isExpanded: $showsDetails) {
            VStack(alignment: .leading, spacing: 8) {
                configurationField("Chip", information.chip)
                configurationField("Configuration", information.configuration)
                configurationField("E-purse", information.epurse)
                configurationField("Issuer area", information.applicationIssuerArea)
                configurationField("Kd / debit key", information.debitKeyState)
                configurationField("Kc / credit key", information.creditKeyState)
                configurationField("PM5 AA1 key match", information.reportedAA1Key)
                configurationField("PM5 AA2 key match", information.reportedAA2Key)
            }
        }
        if !information.logicalCredentialCandidates.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("POSSIBLE CREDENTIAL FORMATS").fontWeight(.semibold)
                Text("Candidates reported by PM5").foregroundStyle(TerminalTheme.secondary)
            }
            ForEach(information.logicalCredentialCandidates) { candidate in
                VStack(alignment: .leading, spacing: 4) {
                    Text(candidate.formatName + (candidate.bitLength.map { " · \($0) bit" } ?? ""))
                        .fontWeight(.medium)
                    Text("FC \(candidate.facilityCode)   CN \(candidate.cardNumber)   Parity: \(candidate.parity)")
                }
            }
        }
    }

    @ViewBuilder
    private func field(_ name: String, _ value: String?) -> some View {
        if let value {
            GridRow(alignment: .top) {
                Text(name.uppercased()).foregroundStyle(TerminalTheme.secondary)
                Text(value).textSelection(.enabled)
            }
        }
    }

    @ViewBuilder
    private func stackedField(_ name: String, _ value: String?) -> some View {
        if let value {
            VStack(alignment: .leading, spacing: 3) {
                Text(name.uppercased()).foregroundStyle(TerminalTheme.secondary)
                CopyableValue(value: value, label: name)
            }
        }
    }

    @ViewBuilder
    private func configurationField(_ name: String, _ value: String?) -> some View {
        if let value {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 20) {
                    Text(name.uppercased())
                        .foregroundStyle(TerminalTheme.secondary)
                        .frame(width: 145, alignment: .leading)
                    Text(value).textSelection(.enabled)
                }
                .fixedSize(horizontal: true, vertical: false)
                stackedField(name, value)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

}

struct RawOutputView: View {
    let output: String

    var body: some View {
        ScrollView(.horizontal) {
            Text(output)
                .textSelection(.enabled)
                .fixedSize(horizontal: true, vertical: false)
        }
    }
}
