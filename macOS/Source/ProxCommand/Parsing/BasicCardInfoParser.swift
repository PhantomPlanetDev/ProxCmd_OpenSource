import Foundation

enum BasicCardInfoParser {
    static func parse(_ output: String, command: DeviceCommand) -> BasicCardInfo? {
        let lines = output.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let echoes = lines.filter { $0.contains(" --> ") }
        guard echoes.count <= 1,
              echoes.allSatisfy({ $0.hasSuffix(" --> " + command.pm5Command) }) else { return nil }
        switch command {
        case .iso14443AInfo:
            guard lines.contains("[=] ---------- ISO14443-A Information ----------"),
                  let uid = unique(#"^\[\+\] UID: ((?:[0-9A-Fa-f]{2} ){9}[0-9A-Fa-f]{2}|(?:[0-9A-Fa-f]{2} ){6}[0-9A-Fa-f]{2}|(?:[0-9A-Fa-f]{2} ){3}[0-9A-Fa-f]{2})(?:\s+[^0-9A-Fa-f].*)?$"#, lines: lines),
                  let atqa = unique(#"^\[\+\] ATQA: ([0-9A-Fa-f]{2} [0-9A-Fa-f]{2})$"#, lines: lines),
                  let sak = unique(#"^\[\+\] SAK: ([0-9A-Fa-f]{2}) \[[0-9]+\]$"#, lines: lines) else { return nil }
            return BasicCardInfo(technology: "ISO 14443-A", identifier: uid.uppercased(), identifierLabel: "UID",
                                 frequency: .hf, atqa: atqa.uppercased(), sak: sak.uppercased(),
                                 clock: nil, rawOutput: output)
        case .em410xReader:
            guard let identifier = unique(#"^\[\+\] EM 410x ID ([0-9A-Fa-f]{10})$"#, lines: lines) else { return nil }
            let clocks = lines.compactMap { capture(#"^\[\+\] EM410x \( (RF/[0-9]+) \)$"#, in: $0) }
            guard clocks.count <= 1 else { return nil }
            return BasicCardInfo(technology: "EM410x", identifier: identifier.uppercased(), identifierLabel: "ID",
                                 frequency: .lf, atqa: nil, sak: nil, clock: clocks.first, rawOutput: output)
        default:
            return nil
        }
    }

    private static func unique(_ pattern: String, lines: [String]) -> String? {
        let values = lines.compactMap { capture(pattern, in: $0) }
        return values.count == 1 ? values[0] : nil
    }

    private static func capture(_ pattern: String, in line: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line) else { return nil }
        return String(line[range])
    }
}
