import SwiftUI

struct HIDProxCardInfoView: View {
    let state: HIDProxReadState
    let scan: ScanResult?
    let formFactorChoices: [String]
    let save: (String, String, String) throws -> Void
    @State private var showsSave = false
    @State private var showsRaw = false
    @State private var showsConfiguration = false
    @State private var saveMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let info = state.result {
                    Text("CARD INFORMATION")
                        .fontWeight(.semibold)
                        .foregroundStyle(TerminalTheme.orange)
                    Text("HID Prox · T55x7")
                        .font(.system(size: 18, weight: .medium, design: .monospaced))
                    field("PHYSICAL TRACE", info.physicalTrace)
                    field("OBSERVED CREDENTIAL", info.observedCredential)
                    field("MODULATION", info.modulation)
                    field("BIT RATE", info.bitRate)
                    CaptureDepthView(depth: CaptureDepth.current(scan: scan,
                        readSucceeded: scan?.detection == .detected &&
                            scan?.primaryIdentifier == info.physicalTrace, capture: nil))
                    if !info.credentialCandidates.isEmpty {
                        Text("POSSIBLE CREDENTIAL FORMATS · REPORTED BY PM5")
                            .foregroundStyle(TerminalTheme.orange)
                        ForEach(info.credentialCandidates.indices, id: \.self) { index in
                            let candidate = info.credentialCandidates[index]
                            Text([candidate.format,
                                  candidate.facilityCode.map { "FC \($0)" },
                                  candidate.cardNumber.map { "CN \($0)" },
                                  candidate.parity.map { "Parity: \($0)" }]
                                .compactMap { $0 }.joined(separator: " · "))
                        }
                    }
                    Button("Save Card") { showsSave = true }
                        .buttonStyle(TerminalButtonStyle(accented: true))
                    DisclosureRow("Configuration", isExpanded: $showsConfiguration) {
                        field("BLOCK 0", info.configuration)
                    }
                    Button(showsRaw ? "Hide Raw Output" : "Show Raw Output") { showsRaw.toggle() }
                    if showsRaw { Text(info.rawOutput).textSelection(.enabled) }
                } else if let message = state.message {
                    Text(message).foregroundStyle(TerminalTheme.secondary)
                } else if state.isReading {
                    ProgressView("Reading card…")
                }
                if let saveMessage { Text(saveMessage).foregroundStyle(TerminalTheme.orange) }
            }
            .font(.system(size: 12, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
        .background(TerminalTheme.surface)
        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(TerminalTheme.border) }
        .sheet(isPresented: $showsSave) {
            if let info = state.result {
                SaveCardView(technology: info.technology, identifier: info.physicalTrace,
                             identifierLabel: "Physical trace", formFactorChoices: formFactorChoices) {
                    name, formFactor, custom in
                    try save(name, formFactor, custom)
                    saveMessage = "Saved to Library"
                }
            }
        }
        .onChange(of: state.result?.physicalTrace) { _, _ in showsRaw = false }
    }

    private func field(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(label).foregroundStyle(TerminalTheme.secondary).frame(width: 165, alignment: .leading)
            Text(value).textSelection(.enabled)
        }
    }
}
