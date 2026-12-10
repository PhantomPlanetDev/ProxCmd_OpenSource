import Foundation

enum IClassInfoParser {
    static func parse(_ output: String) -> IClassCardInfo {
        var result = IClassCardInfo(rawOutput: output)
        let lines = output.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let header = "[=] --- Tag Information -------------------------------------"
        guard lines.filter({ $0 == header }).count == 1,
              let start = lines.firstIndex(of: header) else { return result }
        let echoes = lines.filter { $0.contains(" --> ") }
        guard echoes.count <= 1, echoes.allSatisfy({ $0.hasSuffix(" --> hf iclass info") }) else { return result }
        var sections: [String: [String]] = ["tag": []]
        let headings = [
            "[=] ------------------- Card configuration ------------------": "config",
            "[=] ------------------------ Memory -------------------------": "memory",
            "[=] ----------------------- KeyAccess -----------------------": "access",
            "[=] ----------------------- Fingerprint ---------------------": "fingerprint",
            "[=] ------------------------ Block 7 decoder --------------------------": "decoder"
        ]
        var section = "tag"
        for line in lines.dropFirst(start + 1) {
            if let name = headings[line] {
                guard sections[name] == nil else { return result }
                section = name
                sections[name] = []
            } else if line.hasPrefix("[=] ---") {
                section = "unsupported"
            } else {
                sections[section, default: []].append(line)
            }
        }
        let tag = sections["tag"] ?? []
        let config = sections["config"] ?? []
        let fingerprint = sections["fingerprint"] ?? []
        let bytes = #"((?:[0-9A-Fa-f]{2}\s+){7}[0-9A-Fa-f]{2})"#
        guard let csn = field("CSN:", pattern: #"^\[\+\]\s+CSN:\s+"# + bytes + #"\s+uid$"#, in: tag) else { return result }
        result.technology = "iCLASS / PicoPass"
        result.csn = normalizeHex(csn)
        result.configuration = field("Config:", pattern: #"^\[\+\]\s+Config:\s+"# + bytes + #"\s+card configuration$"#, in: tag).map(normalizeHex)
        result.epurse = field("E-purse:", pattern: #"^\[\+\]\s+E-purse:\s+"# + bytes + #"\s+card challenge, CC$"#, in: tag).map(normalizeHex)
        result.applicationIssuerArea = field("AIA:", pattern: #"^\[\+\]\s+AIA:\s+"# + bytes + #"\s+application issuer area$"#, in: tag).map(normalizeHex)
        result.debitKeyState = field("Kd:", pattern: #"^\[\+\]\s+Kd:\s+-- -- -- -- -- -- -- --\s+debit key \( (hidden|unavailable) \)$"#, in: tag)
        result.creditKeyState = field("Kc:", pattern: #"^\[\+\]\s+Kc:\s+-- -- -- -- -- -- -- --\s+credit key \( (hidden|unavailable) \)$"#, in: tag)
        result.applicationMode = field("mode.", pattern: #"^\[\+\]\s+mode\.{9} (Application \(locked\))$"#, in: config)
        result.securityState = field("crypt.", pattern: #"^\[\+\]\s+crypt\.{8} (Secured page, keys not locked)$"#, in: config)
        let memory = sections["memory"] ?? []
        let memoryLines = memory.filter { $0.contains("KBits/") }
        if memoryLines.count == 1 {
            result.memory = capture(#"^\[=\]\s+([0-9]+ KBits/[0-9]+ App Areas \( [0-9]+ bytes \))$"#, in: memoryLines[0])
        }
        result.credential = field("Credential.", pattern: #"^\[\+\]\s+Credential\.{3} (iCLASS legacy|iCLASS SE)$"#, in: fingerprint)
        result.cardType = field("Card type.", pattern: #"^\[\+\]\s+Card type\.{4} (PicoPass 2K)$"#, in: fingerprint)
        result.chip = field("Card chip.", pattern: #"^\[\+\]\s+Card chip\.{4} (New silicon \(No 14b support\)|Old silicon \(14b support\))$"#, in: fingerprint)
        result.reportedAA1Key = field("AA1 Key.", pattern: #"^\[\+\]\s+AA1 Key\.{6} ([0-9A-Fa-f]{16})$"#, in: fingerprint)?.uppercased()
        result.reportedAA2Key = field("AA2 Key.", pattern: #"^\[\+\]\s+AA2 Key\.{6} ([0-9A-Fa-f]{16})$"#, in: fingerprint)?.uppercased()
        result.decodedCredentials = (sections["decoder"] ?? []).compactMap(parseCredential)
        return result
    }

    nonisolated private static func parseCredential(_ line: String) -> IClassCredentialReport? {
        let formats = [
            ("H10301", #"^\[\+\] \[H10301  \] HID H10301 26-bit +FC: ([0-9]+)  CN: ([0-9]+)  parity \( (ok) \)$"#),
            ("Indala 26-bit", #"^\[\+\] \[ind26   \] Indala 26-bit +FC: ([0-9]+)  CN: ([0-9]+)  parity \( (ok) \)$"#)
        ]
        for (format, pattern) in formats {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { continue }
            let values = (1...3).compactMap { index in
                Range(match.range(at: index), in: line).map { String(line[$0]) }
            }
            guard values.count == 3 else { continue }
            return IClassCredentialReport(format: format, facilityCode: values[0],
                                          cardNumber: values[1], parity: values[2])
        }
        return nil
    }

    private static func field(_ label: String, pattern: String, in lines: [String]) -> String? {
        let matches = lines.filter { $0.hasPrefix("[+] ") && $0.dropFirst(4).trimmingCharacters(in: .whitespaces).hasPrefix(label) }
        guard matches.count == 1 else { return nil }
        return capture(pattern, in: matches[0])
    }

    private static func capture(_ pattern: String, in line: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line) else { return nil }
        return String(line[range])
    }

    nonisolated private static func normalizeHex(_ value: String) -> String {
        value.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").uppercased()
    }
}
