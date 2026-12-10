import Foundation

enum T5577SnapshotParser {
    static func parse(detect: String, dump: String) throws -> T5577Snapshot {
        let fields = configurationFields(in: detect)
        guard fields["Chip type"] == "T55x7",
              let modulation = fields["Modulation"], !modulation.isEmpty,
              let bitRate = fields["Bit rate"], !bitRate.isEmpty,
              let downlinkMode = fields["Downlink mode"], !downlinkMode.isEmpty,
              let block0 = fields["Block0"]?.split(separator: " ").first,
              block0.count == 8, UInt32(block0, radix: 16) != nil else {
            throw T5577SnapshotError.unsupportedTarget
        }
        guard fields["Password set"] == "No" else {
            throw T5577SnapshotError.protectedTarget
        }
        let lower = (detect + dump).lowercased()
        guard !lower.contains("could not detect"), !lower.contains("ambiguous"),
              !lower.contains("favour"), !lower.contains("failed"),
              !lower.contains("safety check"), !lower.contains("warning") else {
            throw T5577SnapshotError.unsupportedTarget
        }
        let pages = try memoryPages(in: dump)
        guard pages[0].count == 8, pages[1].count == 4,
              pages[0][0] == UInt32(block0, radix: 16) else {
            throw T5577SnapshotError.incompleteBackup
        }
        let trace = [pages[1][1], pages[1][2]]
        guard trace.allSatisfy({ $0 != 0 && $0 != UInt32.max }) else {
            throw T5577SnapshotError.uncertainIdentity
        }
        return T5577Snapshot(chipType: "T55x7", modulation: modulation, bitRate: bitRate,
                             downlinkMode: downlinkMode, page0: pages[0], page1: pages[1],
                             rawDetectOutput: detect, rawDumpOutput: dump)
    }

    private static func configurationFields(in output: String) -> [String: String] {
        var fields: [String: String] = [:]
        for line in output.components(separatedBy: .newlines) {
            let clean = line.trimmingCharacters(in: .whitespaces)
            guard clean.hasPrefix("[=]"), let dots = clean.range(of: #"\.{3,}"#, options: .regularExpression) else {
                continue
            }
            let key = clean[clean.index(clean.startIndex, offsetBy: 3)..<dots.lowerBound]
                .trimmingCharacters(in: .whitespaces)
            let value = clean[dots.upperBound...].trimmingCharacters(in: .whitespaces)
            guard fields[key] == nil else { return [:] }
            fields[key] = value
        }
        return fields
    }

    private static func memoryPages(in output: String) throws -> [[UInt32]] {
        var words = [[UInt32]](repeating: [], count: 2)
        var page: Int?
        for line in output.components(separatedBy: .newlines) {
            let clean = line.trimmingCharacters(in: .whitespaces)
            if clean == "[+] Page 0" || clean == "[+] Reading Page 0:" {
                guard page == nil else { throw T5577SnapshotError.incompleteBackup }
                page = 0
                continue
            }
            if clean == "[+] Page 1" || clean == "[+] Reading Page 1:" {
                guard page == 0, words[0].count == 8 else { throw T5577SnapshotError.incompleteBackup }
                page = 1
                continue
            }
            guard clean.hasPrefix("[+]"), clean.contains("|"),
                  !clean.contains("blk |"), !clean.contains("----+") else { continue }
            guard let page, page < 2 else { throw T5577SnapshotError.incompleteBackup }
            let columns = clean.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard columns.count >= 3,
                  columns[0].dropFirst(3).trimmingCharacters(in: .whitespaces) ==
                    String(format: "%02d", words[page].count),
                  columns[1].count == 8,
                  let word = UInt32(columns[1], radix: 16),
                  columns[2].count == 32,
                  columns[2].allSatisfy({ $0 == "0" || $0 == "1" }),
                  UInt32(columns[2], radix: 2) == word else {
                throw T5577SnapshotError.incompleteBackup
            }
            words[page].append(word)
        }
        return words
    }
}
