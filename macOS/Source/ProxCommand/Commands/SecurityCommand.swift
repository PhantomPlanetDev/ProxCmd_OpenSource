import Foundation

enum SecurityCommandError: LocalizedError {
    case unsupportedDictionary
    case unsafePath

    var errorDescription: String? {
        switch self {
        case .unsupportedDictionary: "Select a compatible iCLASS dictionary."
        case .unsafePath: "The dictionary path cannot be used safely."
        }
    }
}

struct SecurityCommand {
    let dictionaryID: UUID
    let dictionaryHash: String
    let clientCommand: String
    let iclassMode: IClassKeyCheckMode
    let outputSensitivity = CommandOutputSensitivity.secret
    let risk = CommandRisk.activeSecurity

    init(dictionary: KeyDictionary, fileURL: URL) throws {
        guard dictionary.family == .iclass, dictionary.isEnabled, dictionary.keyCount > 0,
              dictionary.keyCount <= 100_000,
              dictionary.origin != .deviceLocal else { throw SecurityCommandError.unsupportedDictionary }
        let path = fileURL.standardizedFileURL.path
        guard path.utf8.allSatisfy({ $0 >= 32 && $0 != 127 }),
              !path.contains("\""), !path.contains("\\"),
              !path.contains(";"), !path.contains("|"), !path.contains("&"),
              !path.contains("`"), !path.contains("$") else { throw SecurityCommandError.unsafePath }
        dictionaryID = dictionary.id
        dictionaryHash = dictionary.sha256
        iclassMode = dictionary.checkMode
        clientCommand = "hf iclass chk -f \"" + path + "\"" + iclassMode.commandOption
    }
}
