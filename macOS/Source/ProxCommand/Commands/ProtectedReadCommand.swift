import Foundation

enum ProtectedReadError: LocalizedError {
    case unsupportedCard
    case incompatibleKey
    case changedCard

    var errorDescription: String? {
        switch self {
        case .unsupportedCard: "Read the current iCLASS card before using a saved key."
        case .incompatibleKey: "Select a standard 8-byte iCLASS key for this card. Elite reads are not supported yet."
        case .changedCard: "The card identifier changed. Scan again."
        }
    }
}

struct ProtectedReadCommand {
    let expectedCSN: String
    let keyHex: String
    let clientCommand: String
    let outputSensitivity = CommandOutputSensitivity.secret
    let risk = CommandRisk.readOnly

    var displayedKeyVariants: [String] {
        let bytes = stride(from: 0, to: keyHex.count, by: 2).map { offset in
            let start = keyHex.index(keyHex.startIndex, offsetBy: offset)
            let end = keyHex.index(start, offsetBy: 2)
            return String(keyHex[start..<end])
        }
        return [keyHex, bytes.joined(separator: " "), bytes.joined(separator: ":"),
                bytes.joined(separator: "-")]
    }

    init(scan: ScanResult, information: IClassCardInfo, entry: KeyVaultEntry, keyHex: String) throws {
        guard scan.detection == .detected, scan.technology == "iCLASS / PicoPass",
              let csn = scan.primaryIdentifier, information.csn == csn else {
            throw ProtectedReadError.unsupportedCard
        }
        guard entry.permitsStandardIClassRead,
              entry.physicalIdentifier == nil || entry.physicalIdentifier == csn,
              keyHex.count == 16, keyHex.utf8.allSatisfy({ (48...57).contains($0) ||
                  (65...70).contains($0) || (97...102).contains($0) }) else {
            throw ProtectedReadError.incompatibleKey
        }
        expectedCSN = csn
        self.keyHex = keyHex.uppercased()
        clientCommand = "hf iclass dump --ns -k " + self.keyHex
    }
}

struct ProtectedReadResult {
    let rawOutput: String
    let associatedCSN: String?
    let outcome: ProtectedReadOutcome
}

enum ProtectedReadOutcome {
    case complete
    case unparsed
    case cardChanged
}
