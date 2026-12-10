import Foundation

enum IClassKeyCheckParser {
    static func parse(_ output: String, expectedCSN: String, command: SecurityCommand) -> SecurityCheckResult {
        let lines = output.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let csns = lines.compactMap { capture(#"^\[\+\] +CSN: ((?:[0-9A-Fa-f]{2} ){7}[0-9A-Fa-f]{2})$"#, in: $0) }
        let matches = lines.compactMap { capture(#"^\[\+\] Found valid key ([0-9A-Fa-f]{16})$"#, in: $0) }
        let hasCompleted = lines.contains { $0.hasPrefix("[+] time in iclass chk ") && $0.hasSuffix(" seconds") }
        let hasSearch = lines.contains("[+] Searching for DEBIT key...")
        let hasFailure = lines.contains { $0.hasPrefix("[-]") || $0.hasPrefix("[!]") || $0.contains("aborted") || $0.contains("time out") }
        let csn = csns.count == 1 ? csns[0].uppercased() : nil
        let outcome: SecurityCheckOutcome
        if csn != nil && csn != expectedCSN {
            outcome = .cardChanged
        } else if csn == nil || !hasCompleted || !hasSearch || hasFailure || matches.count > 1 {
            outcome = .unknown
        } else if let key = matches.first {
            outcome = .matched(key.uppercased())
        } else {
            outcome = .noMatch
        }
        return SecurityCheckResult(outcome: outcome, csn: csn,
                                   dictionaryID: command.dictionaryID,
                                   dictionaryHash: command.dictionaryHash,
                                   rawOutput: output, iclassMode: command.iclassMode)
    }

    private static func capture(_ pattern: String, in line: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line) else { return nil }
        return String(line[range])
    }
}
