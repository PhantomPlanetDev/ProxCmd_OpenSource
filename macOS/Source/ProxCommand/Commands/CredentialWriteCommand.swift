import Foundation

enum CredentialWriteCommand: Equatable {
    case hidProx(String)
    case em410x(String, Int)
    case verifyLFScan

    init?(card: SavedCard) {
        if let info = card.hidReadInformation,
           card.identity.technology == "T5577", info.physicalTrace == card.identity.identifier,
           info.observedCredential.count == 24,
           info.observedCredential.contains(where: { $0 != "0" }),
           info.observedCredential.allSatisfy(\.isHexDigit) {
            self = .hidProx(info.observedCredential.uppercased())
        } else if let info = card.basicReadInformation,
                  card.identity.technology == "EM410x", info.technology == "EM410x",
                  info.identifier.uppercased() == card.identity.identifier.uppercased(),
                  info.identifier.count == 10, info.identifier.allSatisfy(\.isHexDigit),
                  let clock = info.clock == "RF/32" ? 32 : info.clock == "RF/64" ? 64 : nil {
            self = .em410x(info.identifier.uppercased(), clock)
        } else {
            return nil
        }
    }

    var risk: CommandRisk {
        self == .verifyLFScan ? .readOnly : .write
    }

    var clientCommand: String {
        switch self {
        case .hidProx(let raw): "lf hid clone -r " + raw
        case .em410x(let identifier, let clock): "lf em 410x clone --id " + identifier + " --clk " + String(clock)
        case .verifyLFScan: "lf search"
        }
    }

    var sourceTechnology: String {
        switch self {
        case .hidProx: "HID Prox"
        case .em410x: "EM410x"
        case .verifyLFScan: ""
        }
    }

    func matches(_ scan: ScanResult?) -> Bool {
        guard let scan, scan.detection == .detected else { return false }
        switch self {
        case .hidProx(let raw): return scan.technology == "HID Prox" && scan.observedCredential == raw
        case .em410x(let identifier, _): return scan.technology == "EM410x" && scan.primaryIdentifier == identifier
        case .verifyLFScan: return false
        }
    }
}
