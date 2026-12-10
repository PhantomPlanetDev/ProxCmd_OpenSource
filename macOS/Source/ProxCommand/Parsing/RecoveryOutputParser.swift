import Foundation

enum RecoveryOutputParser {
    static func parse(_ output: String, command: RecoveryCommand,
                      expectedIdentifier: String?, cancelled: Bool = false) -> RecoveryResult {
        let lines = output.components(separatedBy: .newlines).map { line in
            line.replacingOccurrences(of: #"^\[(?:\+|=|!|-|#)\]\s*"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
        }
        let failed = zip(output.components(separatedBy: .newlines), lines).contains { raw, line in
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            return ((trimmed.hasPrefix("[-]") || trimmed.hasPrefix("[!]")) && line != "No keys found") ||
                line.localizedCaseInsensitiveContains("aborted") ||
                line.localizedCaseInsensitiveContains("timeout") ||
                line.localizedCaseInsensitiveContains("could not") ||
                line.localizedCaseInsensitiveContains("invalid argument")
        }
        let reportedCSNs = lines.compactMap { capture(#"^CSN: ((?:[0-9A-Fa-f]{2} ){7}[0-9A-Fa-f]{2})$"#, $0) }
        let reportedCSN = reportedCSNs.count == 1 ? reportedCSNs[0] : nil
        let identityChanged = command.method == .iclassDictionary &&
            reportedCSN != nil && expectedIdentifier != nil &&
            reportedCSN?.uppercased() != expectedIdentifier?.uppercased()
        let keys: [RecoveredKey]
        switch command.method {
        case .classicDictionary: keys = classicKeys(lines)
        case .iclassDictionary:
            keys = lines.compactMap { line in
                guard let hex = capture(#"^Found valid key ([0-9A-Fa-f]{16})$"#, line) else { return nil }
                return RecoveredKey(hex: hex.uppercased(), role: .other, sector: nil,
                                    application: nil, verified: true)
            }
        case .ultralightDictionary:
            keys = lines.compactMap { line in
                guard let hex = capture(#"^Target key [0-2] -- found valid key \[ ([0-9A-Fa-f]{32}) \]$"#, line) else { return nil }
                return RecoveredKey(hex: hex.uppercased(), role: .other, sector: nil,
                                    application: nil, verified: true)
            }
        case .plusDictionary: keys = plusKeys(lines)
        case .desfireDictionary:
            keys = lines.compactMap { line in
                guard let hex = capture(#"^Found (?:DES|2TDEA|3TDEA|AES) Key [0-9]{2}\.\.\. ([0-9A-Fa-f]{16}|[0-9A-Fa-f]{32}|[0-9A-Fa-f]{48})$"#, line) else { return nil }
                return RecoveredKey(hex: hex.uppercased(), role: .applicationKey, sector: nil,
                                    application: nil, verified: true)
            }
        }
        let completion: Bool
        switch command.method {
        case .classicDictionary: completion = lines.contains { $0.hasPrefix("Time in checkkeys (fast) ") }
        case .iclassDictionary: completion = lines.contains { $0.hasPrefix("time in iclass chk ") }
        case .ultralightDictionary: completion = !keys.isEmpty
        case .plusDictionary: completion = lines.contains { $0.hasPrefix("time in checkkeys ") }
        case .desfireDictionary: completion = lines.contains { $0.hasPrefix("Checking aid ") }
        }
        let noKeys = lines.contains("No keys found")
        let outcome: RecoveryOutcome
        if cancelled { outcome = .cancelled }
        else if identityChanged { outcome = .cardChanged }
        else if failed || !completion ||
                    (command.method == .iclassDictionary &&
                     (reportedCSN == nil || !lines.contains("Searching for DEBIT key..."))) {
            outcome = .unparsed
        } else if !keys.isEmpty {
            outcome = hasMissingKeys(lines, method: command.method) ? .partial : .found
        } else if noKeys || command.method == .iclassDictionary {
            outcome = .noKeyFound
        } else { outcome = .unparsed }
        let associated = command.method == .iclassDictionary &&
            [.found, .partial, .noKeyFound].contains(outcome) ? reportedCSN?.uppercased() : nil
        return RecoveryResult(method: command.method, technology: command.family, outcome: outcome,
                              keys: outcome == .cardChanged || outcome == .unparsed || outcome == .cancelled ? [] : keys,
                              rawOutput: output, associatedPhysicalIdentifier: associated, iclassMode: command.iclassMode)
    }

    private static func classicKeys(_ lines: [String]) -> [RecoveredKey] {
        guard lines.contains(where: { $0.contains("Sec | Blk | key A") }) else { return [] }
        return lines.flatMap { line -> [RecoveredKey] in
            let parts = line.split(separator: "|", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 6, let sector = Int(parts[0]), Int(parts[1]) != nil else { return [] }
            return [(2, KeyRole.keyA), (4, KeyRole.keyB)].compactMap { index, role in
                guard parts[index].range(of: #"^[0-9A-Fa-f]{12}$"#, options: .regularExpression) != nil,
                      parts[index + 1] != "0" else { return nil }
                return RecoveredKey(hex: parts[index].uppercased(), role: role,
                                    sector: sector, application: nil, verified: true)
            }
        }
    }

    private static func plusKeys(_ lines: [String]) -> [RecoveredKey] {
        guard lines.contains(where: { $0.contains("Sec | key A") }) else { return [] }
        return lines.flatMap { line -> [RecoveredKey] in
            let parts = line.split(separator: "|", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 3, let sector = Int(parts[0]) else { return [] }
            return [(1, KeyRole.keyA), (2, KeyRole.keyB)].compactMap { index, role in
                guard parts[index].range(of: #"^[0-9A-Fa-f]{32}$"#, options: .regularExpression) != nil else { return nil }
                return RecoveredKey(hex: parts[index].uppercased(), role: role,
                                    sector: sector, application: nil, verified: true)
            }
        }
    }

    private static func hasMissingKeys(_ lines: [String], method: RecoveryMethod) -> Bool {
        switch method {
        case .classicDictionary: lines.contains { $0.contains("------------") && $0.contains("|") }
        case .plusDictionary: lines.contains { $0.contains("--------------------------------") && $0.contains("|") }
        default: false
        }
    }

    private static func capture(_ pattern: String, _ line: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line) else { return nil }
        return String(line[range])
    }
}
