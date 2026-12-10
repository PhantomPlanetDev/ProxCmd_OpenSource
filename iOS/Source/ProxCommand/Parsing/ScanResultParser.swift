import Foundation

enum ScanResultParser {
    static func parse(_ output: String, command: DeviceCommand) -> ScanResult? {
        guard command.category == .scan else { return nil }
        let frequency: ScanFrequency = command == .hfSearch ? .hf : .lf
        let lines = output.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        func result(_ detection: ScanDetection, technology: String? = nil,
                    identifier: String? = nil, label: String? = nil) -> ScanResult {
            ScanResult(frequency: frequency, detection: detection, technology: technology,
                       primaryIdentifier: identifier, identifierLabel: label,
                       rawOutput: output, command: command)
        }
        let successLines = lines.filter { $0.hasPrefix("[+] Valid ") }
        let noHF = lines.contains("[!] No known/supported 13.56 MHz tags found")
        let noLF = lines.contains("[-] No known 125/134 kHz tags found!")
        let echoes = lines.filter { $0.contains(" --> ") }
        if echoes.contains(where: { !$0.hasSuffix(" --> " + command.pm5Command) }) || echoes.count > 1 {
            return result(.unknown)
        }
        if successLines.isEmpty {
            if frequency == .hf, noHF, !noLF,
               !lines.contains(where: { $0.hasPrefix("[+] ") }) {
                return result(.notDetected)
            }
            if frequency == .lf, noLF, !noHF,
               lines.last == "[=] Couldn't identify a chipset",
               !lines.contains(where: { $0.hasPrefix("[+] ") }) {
                return result(.notDetected)
            }
            return result(.unknown)
        }
        guard successLines.count == 1, !noHF, !noLF else { return result(.unknown) }
        if frequency == .hf, successLines[0] == "[+] Valid iCLASS tag / PicoPass tag found" {
            let identifiers = lines.compactMap {
                capture(#"^\[\+\] iCLASS / Picopass CSN: ((?:[0-9A-Fa-f]{2} ){7}[0-9A-Fa-f]{2})$"#, in: $0)
            }
            guard identifiers.count == 1,
                  lines.filter({ $0.hasPrefix("[+] iCLASS / Picopass CSN:") }).count == 1,
                  let identifierLine = lines.firstIndex(where: { $0.hasPrefix("[+] iCLASS / Picopass CSN: ") }),
                  let successLine = lines.firstIndex(of: successLines[0]), identifierLine + 1 == successLine else {
                return result(.unknown)
            }
            return result(.detected, technology: "iCLASS / PicoPass",
                          identifier: identifiers[0].uppercased(), label: "CSN")
        }
        if frequency == .hf, successLines[0] == "[+] Valid ISO 14443-A tag found" {
            let identifiers = lines.compactMap {
                capture(#"^\[\+\] UID: ((?:[0-9A-Fa-f]{2} ){9}[0-9A-Fa-f]{2}|(?:[0-9A-Fa-f]{2} ){6}[0-9A-Fa-f]{2}|(?:[0-9A-Fa-f]{2} ){3}[0-9A-Fa-f]{2})(?:\s+[^0-9A-Fa-f].*)?$"#, in: $0)
            }
            guard identifiers.count == 1,
                  lines.filter({ $0.hasPrefix("[+] UID:") }).count == 1,
                  let identifierLine = lines.firstIndex(where: { $0.hasPrefix("[+] UID:") }),
                  let successLine = lines.firstIndex(of: successLines[0]), identifierLine < successLine else {
                return result(.unknown)
            }
            return result(.detected, technology: "ISO 14443-A", identifier: identifiers[0].uppercased(), label: "UID")
        }
        if frequency == .lf, successLines[0] == "[+] Valid EM410x ID found!" {
            let identifiers = lines.compactMap { capture(#"^\[\+\] EM 410x ID ([0-9A-Fa-f]{10})$"#, in: $0) }
            guard identifiers.count == 1,
                  lines.filter({ $0.hasPrefix("[+] EM 410x ID") }).count == 1,
                  let identifierLine = lines.firstIndex(where: { $0.hasPrefix("[+] EM 410x ID ") }),
                  let successLine = lines.firstIndex(of: successLines[0]), identifierLine < successLine else {
                return result(.unknown)
            }
            return result(.detected, technology: "EM410x", identifier: identifiers[0].uppercased(), label: "ID")
        }
        if frequency == .lf, successLines[0] == "[+] Valid HID Prox ID found!" {
            let rawValues = lines.compactMap {
                capture(#"^\[=\] raw: ([0-9A-Fa-f]{24})$"#, in: $0)
            }
            guard rawValues.count == 1,
                  lines.filter({ $0.hasPrefix("[=] raw:") }).count == 1 else {
                return result(.unknown)
            }
            let chipsetLines = lines.filter { $0.hasPrefix("[+] Chipset") }
            let chipset = chipsetLines.count == 1 &&
                (chipsetLines[0] == "[+] Chipset... T55xx" ||
                 chipsetLines[0] == "[+] Chipset detection: T55xx") ? "T55xx" : nil
            let candidates = lines.compactMap { credentialCandidate($0) }
            return ScanResult(frequency: .lf, detection: .detected,
                              technology: "HID Prox", primaryIdentifier: nil,
                              identifierLabel: nil, rawOutput: output, command: command,
                              chipset: chipset, observedCredential: rawValues[0].uppercased(),
                              credentialCandidates: candidates)
        }
        return result(.unknown)
    }

    private static func credentialCandidate(_ line: String) -> ScanCredentialCandidate? {
        guard let format = capture(#"^\[\+\] \[[A-Za-z0-9]{1,8}\s*\] (.+?)\s{2,}(?:FC:|CN:)"#, in: line) else {
            return nil
        }
        let facilityCode = capture(#"(?:^|\s)FC:\s*([0-9]+)(?:\s|$)"#, in: line)
        let cardNumber = capture(#"(?:^|\s)CN:\s*([0-9]+)(?:\s|$)"#, in: line)
        guard facilityCode != nil || cardNumber != nil else { return nil }
        let parity = capture(#"parity \( (ok|fail) \)$"#, in: line)
        return ScanCredentialCandidate(format: format, facilityCode: facilityCode,
                                       cardNumber: cardNumber, parity: parity)
    }

    private static func capture(_ pattern: String, in line: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line) else { return nil }
        return String(line[range])
    }
}
