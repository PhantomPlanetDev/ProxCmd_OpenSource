import Foundation

enum ProtectedReadOutputParser {
    static func outcome(in output: String) -> ProtectedReadOutcome {
        let lines = output.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return lines.contains("[=] Called with no save option") ? .complete : .unparsed
    }

    static func reportedCSNs(in output: String) -> [String] {
        let patterns = [
            #"^\[\+\]\s+CSN:\s+((?:[0-9A-Fa-f]{2}\s+){7}[0-9A-Fa-f]{2})(?:\s+uid)?\s*$"#,
            #"^\[\+\]\s+iCLASS / Picopass CSN:\s+((?:[0-9A-Fa-f]{2}\s+){7}[0-9A-Fa-f]{2})\s*$"#
        ]
        return output.components(separatedBy: .newlines).compactMap { line in
            let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
            for pattern in patterns {
                guard let match = value.range(of: pattern, options: .regularExpression) else { continue }
                let matched = String(value[match])
                guard let csnRange = matched.range(of: #"(?:[0-9A-Fa-f]{2}\s+){7}[0-9A-Fa-f]{2}"#,
                                                   options: .regularExpression) else { continue }
                return matched[csnRange].split(whereSeparator: \.isWhitespace).joined(separator: " ").uppercased()
            }
            return nil
        }
    }
}
