enum ScanFrequency: String, Codable {
    case hf = "HF"
    case lf = "LF"
}

enum ScanDetection {
    case detected
    case notDetected
    case unknown
}

struct ScanResult {
    let frequency: ScanFrequency
    let detection: ScanDetection
    let technology: String?
    let primaryIdentifier: String?
    let identifierLabel: String?
    let rawOutput: String
    let command: DeviceCommand
    var chipset: String? = nil
    var observedCredential: String? = nil
    var credentialCandidates: [ScanCredentialCandidate] = []
}

struct ScanCredentialCandidate: Codable, Equatable {
    let format: String
    let facilityCode: String?
    let cardNumber: String?
    let parity: String?
}
