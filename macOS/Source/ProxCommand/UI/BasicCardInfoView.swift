import SwiftUI

struct BasicCardInfoView: View {
    let state: BasicReadState
    let scan: ScanResult?
    let formFactorChoices: [String]
    let saveCard: (String, String, String) throws -> Void
    @State private var showsRawOutput = false
    @State private var showsSaveCard = false

    private var canSave: Bool {
        guard state.message == nil, let result = state.result else { return false }
        return scan?.detection == .detected && scan?.primaryIdentifier == result.identifier
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("CARD INFORMATION").fontWeight(.semibold)
                if let message = state.message {
                    Text(message).foregroundStyle(TerminalTheme.orange)
                }
                if let information = state.result {
                    BasicInformationFields(information: information)
                    CaptureDepthView(depth: CaptureDepth.current(scan: scan,
                        readSucceeded: canSave, capture: nil))
                    if canSave {
                        Button("Save to Library") { showsSaveCard = true }
                            .buttonStyle(TerminalButtonStyle(accented: true))
                    }
                }
                Button(showsRawOutput ? "Hide Raw Output" : "Show Raw Output") {
                    showsRawOutput.toggle()
                }
                if showsRawOutput { RawOutputView(output: state.result?.rawOutput ?? state.output) }
            }
            .font(.system(size: 12, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
        .background(TerminalTheme.surface)
        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(TerminalTheme.border) }
        .onChange(of: state.result?.rawOutput) { _, _ in showsRawOutput = false }
        .sheet(isPresented: $showsSaveCard) {
            if let information = state.result {
                SaveCardView(technology: information.technology,
                             identifier: information.identifier,
                             identifierLabel: information.identifierLabel,
                             formFactorChoices: formFactorChoices, saveCard: saveCard)
            }
        }
    }
}

struct BasicInformationFields: View {
    let information: BasicCardInfo

    var body: some View {
        Text(information.technology).font(.system(size: 18, weight: .medium, design: .monospaced))
        Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
            field(information.identifierLabel, information.identifier)
            field("ATQA", information.atqa)
            field("SAK", information.sak)
            field("Clock", information.clock)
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
}
