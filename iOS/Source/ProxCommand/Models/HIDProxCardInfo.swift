import Foundation

struct HIDProxCardInfo: Codable, Equatable {
    let technology: String
    let physicalTrace: String
    let chipType: String
    let modulation: String
    let bitRate: String
    let observedCredential: String
    let credentialCandidates: [ScanCredentialCandidate]
    let configuration: String
    let page0: [UInt32]
    let page1: [UInt32]
    let rawOutput: String

    init(technology: String, physicalTrace: String, chipType: String,
         modulation: String, bitRate: String, observedCredential: String,
         credentialCandidates: [ScanCredentialCandidate], configuration: String,
         page0: [UInt32], page1: [UInt32], rawOutput: String) {
        self.technology = technology
        self.physicalTrace = physicalTrace
        self.chipType = chipType
        self.modulation = modulation
        self.bitRate = bitRate
        self.observedCredential = observedCredential
        self.credentialCandidates = credentialCandidates
        self.configuration = configuration
        self.page0 = page0
        self.page1 = page1
        self.rawOutput = rawOutput
    }

    init(scan: ScanResult, snapshot: T5577Snapshot, validationOutput: String = "") throws {
        guard scan.detection == .detected, scan.technology == "HID Prox",
              scan.chipset == "T55xx", let observedCredential = scan.observedCredential,
              observedCredential.count == 24, observedCredential.contains(where: { $0 != "0" }) else {
            throw T5577SnapshotError.unsupportedTarget
        }
        technology = "HID Prox"
        physicalTrace = snapshot.trace
        chipType = snapshot.chipType
        modulation = snapshot.modulation
        bitRate = snapshot.bitRate
        self.observedCredential = observedCredential
        credentialCandidates = scan.credentialCandidates
        configuration = snapshot.configuration
        page0 = snapshot.page0
        page1 = snapshot.page1
        rawOutput = validationOutput.isEmpty ? snapshot.rawOutput : snapshot.rawOutput + "\n" + validationOutput
    }
}
