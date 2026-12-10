import Foundation

enum CloneVerificationStatus: String {
    case match = "Match"
    case mismatch = "Mismatch"
    case compatible = "Compatible"
    case expectedDifference = "Different · Expected"
    case unavailable = "Unavailable"
}

struct CloneVerificationField: Identifiable {
    let id: String
    let expected: String?
    let actual: String?
    let status: CloneVerificationStatus
}

struct CloneVerificationResult {
    let fields: [CloneVerificationField]
    let verified: Bool
    let verifiedPayloadDescription: String?

    static func evaluate(command: CredentialWriteCommand, source: SavedCard,
                         targetBefore: T5577Snapshot, targetAfter: T5577Snapshot,
                         scan: ScanResult?) -> Self {
        var fields = [CloneVerificationField]()
        func compare(_ name: String, _ expected: String?, _ actual: String?, required: Bool = false) -> Bool {
            let status: CloneVerificationStatus = expected == nil || actual == nil ? .unavailable :
                expected == actual ? .match : .mismatch
            fields.append(CloneVerificationField(id: name, expected: expected, actual: actual, status: status))
            return status == .match || (!required && status == .unavailable)
        }
        let credentialMatch: Bool
        switch command {
        case .hidProx(let raw):
            credentialMatch = compare("Raw Credential", raw, scan?.observedCredential, required: true)
            fields.append(CloneVerificationField(id: "Technology", expected: "HID Prox", actual: scan?.technology,
                                                status: scan?.technology == "HID Prox" ? .match : .mismatch))
            return Self(fields: fields + context(source: source, before: targetBefore, after: targetAfter),
                        verified: credentialMatch && scan?.technology == "HID Prox" &&
                            targetBefore.identity == targetAfter.identity,
                        verifiedPayloadDescription: credentialMatch ? "Raw credential verified" : nil)
        case .em410x(let identifier, _):
            credentialMatch = compare("Credential", identifier, scan?.primaryIdentifier, required: true)
            fields.append(CloneVerificationField(id: "Format", expected: "EM410x", actual: scan?.technology,
                                                status: scan?.technology == "EM410x" ? .match : .mismatch))
            return Self(fields: fields + context(source: source, before: targetBefore, after: targetAfter),
                        verified: credentialMatch && scan?.technology == "EM410x" &&
                            targetBefore.identity == targetAfter.identity,
                        verifiedPayloadDescription: credentialMatch ? "Credential ID verified" : nil)
        case .verifyLFScan:
            return Self(fields: [], verified: false, verifiedPayloadDescription: nil)
        }
    }

    private static func context(source: SavedCard, before: T5577Snapshot,
                                after: T5577Snapshot) -> [CloneVerificationField] {
        [CloneVerificationField(id: "Target Media", expected: "T55x7", actual: after.chipType,
                                status: before.identity == after.identity ? .compatible : .mismatch),
         CloneVerificationField(id: "Physical Identity", expected: source.identity.identifier,
                                actual: after.identity.identifier,
                                status: source.identity == after.identity ? .match : .expectedDifference)]
    }
}
