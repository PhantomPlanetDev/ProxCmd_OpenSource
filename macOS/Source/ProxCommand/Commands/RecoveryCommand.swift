import Foundation

enum RecoveryCommandError: LocalizedError {
    case incompatibleDictionary
    case unsafePath
    case unsupportedCard

    var errorDescription: String? {
        switch self {
        case .incompatibleDictionary: "Select an enabled dictionary for this card."
        case .unsafePath: "The dictionary path cannot be used safely."
        case .unsupportedCard: "This card has not been identified precisely enough for key checking."
        }
    }
}

struct RecoveryCommand {
    let method: RecoveryMethod
    let family: KeyFamily
    let dictionaryID: UUID
    let dictionaryHash: String
    let clientCommand: String
    let iclassMode: IClassKeyCheckMode?
    let outputSensitivity = CommandOutputSensitivity.secret
    let risk = CommandRisk.activeSecurity

    init(method: RecoveryMethod, dictionary: KeyDictionary, fileURL: URL,
         scan: ScanResult) throws {
        guard RecoveryCapabilityRegistry.matches(method, technology: scan.technology),
              scan.detection == .detected else { throw RecoveryCommandError.unsupportedCard }
        guard method.compatibleFamilies.contains(dictionary.family), dictionary.isEnabled,
              dictionary.keyCount > 0, dictionary.keyCount <= 100_000,
              dictionary.iclassMode == nil || dictionary.family == .iclass, dictionary.origin != .deviceLocal else {
            throw RecoveryCommandError.incompatibleDictionary
        }
        let path = fileURL.standardizedFileURL.path
        guard path.utf8.allSatisfy({ $0 >= 32 && $0 != 127 }),
              !path.contains(where: { "\"\\;|&`$".contains($0) }) else {
            throw RecoveryCommandError.unsafePath
        }
        self.method = method
        family = dictionary.family
        iclassMode = method == .iclassDictionary ? dictionary.checkMode : nil
        dictionaryID = dictionary.id
        dictionaryHash = dictionary.sha256
        let option = " -f \"" + path + "\""
        switch method {
        case .classicDictionary: clientCommand = "hf mf fchk --1k" + option
        case .iclassDictionary: clientCommand = "hf iclass chk" + option + (iclassMode?.commandOption ?? "")
        case .ultralightDictionary: clientCommand = "hf mfu chk" + option
        case .plusDictionary: clientCommand = "hf mfp chk" + option
        case .desfireDictionary: clientCommand = "hf mfdes chk" + option
        }
    }
}
