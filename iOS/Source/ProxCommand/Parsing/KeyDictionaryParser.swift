import Foundation

enum KeyDictionaryParseError: LocalizedError {
    case invalidEncoding
    case invalidEntry
    case empty

    var errorDescription: String? {
        switch self {
        case .invalidEncoding: "The dictionary is not UTF-8 text."
        case .invalidEntry: "The dictionary contains an invalid key for the selected technology."
        case .empty: "The dictionary contains no keys."
        }
    }
}

enum KeyDictionaryParser {
    struct Validation: Equatable {
        let validKeyCount: Int
        let invalidLineCount: Int
        let duplicateKeyCount: Int
    }

    static func analyze(_ data: Data, family: KeyFamily) throws -> Validation {
        guard let text = String(data: data, encoding: .utf8) else { throw KeyDictionaryParseError.invalidEncoding }
        var keys = Set<String>()
        var valid = 0
        var invalid = 0
        var duplicate = 0
        for line in text.components(separatedBy: .newlines) {
            let content = line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)[0]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !content.isEmpty else { continue }
            guard family.allowedKeyByteCounts.contains(content.utf8.count / 2),
                  content.utf8.count.isMultiple(of: 2),
                  content.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else {
                invalid += 1
                continue
            }
            valid += 1
            if !keys.insert(content.uppercased()).inserted { duplicate += 1 }
        }
        return Validation(validKeyCount: valid, invalidLineCount: invalid,
                          duplicateKeyCount: duplicate)
    }

    static func countKeys(in data: Data, family: KeyFamily) throws -> Int {
        let validation = try analyze(data, family: family)
        guard validation.invalidLineCount == 0 else { throw KeyDictionaryParseError.invalidEntry }
        guard validation.validKeyCount > 0 else { throw KeyDictionaryParseError.empty }
        return validation.validKeyCount
    }
}
