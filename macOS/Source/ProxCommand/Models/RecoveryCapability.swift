import Foundation

enum RecoveryMethod: String, CaseIterable, Identifiable {
    case classicDictionary = "Classic dictionary check"
    case iclassDictionary = "iCLASS dictionary check"
    case ultralightDictionary = "Ultralight key check"
    case plusDictionary = "MIFARE Plus key check"
    case desfireDictionary = "DESFire key check"

    var id: String { rawValue }

    var family: KeyFamily {
        switch self {
        case .classicDictionary: .mifareClassic
        case .iclassDictionary: .iclass
        case .ultralightDictionary: .ultralightC
        case .plusDictionary: .mifarePlus
        case .desfireDictionary: .desfire
        }
    }

    var compatibleFamilies: Set<KeyFamily> {
        switch self {
        case .ultralightDictionary: [.ultralightC, .ultralightAES]
        default: [family]
        }
    }
}

enum RecoverySafetyClass: String {
    case activeSecurity
    case physicalMutation
}

enum RecoveryPrerequisite: String {
    case connectedDevice
    case positivelyIdentifiedCard
    case compatibleDictionary
    case matchingPhysicalIdentity
}

struct RecoveryCapability: Identifiable {
    let method: RecoveryMethod
    let prerequisites: [RecoveryPrerequisite]
    let safety: RecoverySafetyClass
    let available: Bool
    let reason: String?

    var id: RecoveryMethod { method }
}

enum RecoveryCapabilityRegistry {
    static func capabilities(scan: ScanResult?, connected: Bool,
                             dictionaries: [KeyDictionary]) -> [RecoveryCapability] {
        RecoveryMethod.allCases.map { method in
            let identified = scan?.detection == .detected && scan?.primaryIdentifier != nil &&
                matches(method, technology: scan?.technology)
            let matching = dictionaries.contains { method.compatibleFamilies.contains($0.family) &&
                $0.isEnabled && $0.keyCount > 0 && $0.origin != .deviceLocal }
            let reason: String? = !connected ? "Connect a device." :
                !identified ? "Identify a compatible card first." :
                !matching ? "Add or enable a compatible dictionary." : nil
            return RecoveryCapability(method: method,
                                      prerequisites: [.connectedDevice, .positivelyIdentifiedCard,
                                                      .compatibleDictionary, .matchingPhysicalIdentity],
                                      safety: .activeSecurity, available: reason == nil, reason: reason)
        }
    }

    static func matches(_ method: RecoveryMethod, technology: String?) -> Bool {
        switch method {
        case .iclassDictionary: technology == "iCLASS / PicoPass"
        case .classicDictionary: technology == "MIFARE Classic 1K"
        case .ultralightDictionary: technology == "MIFARE Ultralight C" || technology == "MIFARE Ultralight AES"
        case .plusDictionary: technology == "MIFARE Plus"
        case .desfireDictionary: technology == "MIFARE DESFire"
        }
    }
}

struct RecoveredKey: Equatable {
    let hex: String
    let role: KeyRole
    let sector: Int?
    let application: String?
    let verified: Bool
}

enum RecoveryOutcome: Equatable {
    case found
    case partial
    case noKeyFound
    case cancelled
    case unparsed
    case cardChanged
}

struct RecoveryResult {
    let method: RecoveryMethod
    let technology: KeyFamily
    let outcome: RecoveryOutcome
    let keys: [RecoveredKey]
    let rawOutput: String
    let associatedPhysicalIdentifier: String?
    var iclassMode: IClassKeyCheckMode? = nil
}
