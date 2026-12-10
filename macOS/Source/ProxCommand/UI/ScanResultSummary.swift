import SwiftUI

struct ScanResultSummary: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let result: ScanResult
    var readCard: (() -> Void)? = nil
    var canReadCard = false

    private var title: String {
        switch result.detection {
        case .detected: "CARD DETECTED"
        case .notDetected: "NO CARD DETECTED"
        case .unknown: "UNKNOWN CARD"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if result.detection == .detected {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolEffect(.bounce, value: !reduceMotion && result.detection == .detected ? result.rawOutput : "")
                }
                Text(title)
            }
            .font(.system(size: 13, weight: .semibold, design: .monospaced))
            .foregroundStyle(result.detection == .unknown ? TerminalTheme.orange : TerminalTheme.green)
            if let technology = result.technology {
                Text(technology).font(.system(size: 18, weight: .medium, design: .monospaced))
            }
            Text(result.frequency == .hf ? "HF • 13.56 MHz" : "LF • 125/134 kHz")
                .foregroundStyle(TerminalTheme.secondary)
            CaptureDepthView(depth: CaptureDepth.current(scan: result, readSucceeded: false, capture: nil))
            if let identifier = result.primaryIdentifier {
                Text(result.identifierLabel ?? "Identifier").foregroundStyle(TerminalTheme.secondary)
                Text(identifier).font(.system(size: 16, weight: .medium, design: .monospaced))
                    .textSelection(.enabled)
            }
            if let chipset = result.chipset {
                Text("CHIPSET  " + chipset).foregroundStyle(TerminalTheme.secondary)
            }
            if let credential = result.observedCredential {
                Text("OBSERVED CREDENTIAL").foregroundStyle(TerminalTheme.secondary)
                Text(credential).textSelection(.enabled)
                Text("Credential data is not a unique physical tag identifier.")
                    .foregroundStyle(TerminalTheme.secondary)
            }
            if !result.credentialCandidates.isEmpty {
                Text("POSSIBLE CREDENTIAL FORMATS").fontWeight(.semibold)
                Text("Reported by reader").foregroundStyle(TerminalTheme.secondary)
                ForEach(Array(result.credentialCandidates.enumerated()), id: \.offset) { _, candidate in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(candidate.format)
                        HStack(spacing: 12) {
                            if let fc = candidate.facilityCode { Text("FC " + fc) }
                            if let cn = candidate.cardNumber { Text("CN " + cn) }
                            if let parity = candidate.parity { Text("Parity: " + parity) }
                        }
                        .foregroundStyle(TerminalTheme.secondary)
                    }
                }
            }
            if result.detection == .detected, canReadCard, let readCard {
                Button("Read Card", action: readCard)
                    .buttonStyle(ProxControlStyle(role: .primary))
                    .disabled(!canReadCard)
            } else if result.technology == "HID Prox" {
                Text(result.chipset == "T55xx" ? "Connect a compatible reader over USB to read this T55x7 tag." :
                     "A supported physical T55x7 target is required for deeper reading.")
                    .foregroundStyle(TerminalTheme.secondary)
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(TerminalTheme.surface)
        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(TerminalTheme.border) }
    }
}
