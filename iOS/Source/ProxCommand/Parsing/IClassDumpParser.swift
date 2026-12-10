import Foundation

enum IClassDumpParser {
    static func parse(_ output: String, expectedCSN: String,
                      family: PhysicalDeviceFamily, at date: Date = Date(), imageData: Data? = nil) -> DeepCapture? {
        guard family == .proxmark5,
              output.contains("Tag memory"), output.contains("block#  | data"),
              (output.contains("Called with no save option") || output.contains("saving dump file - ")),
              !output.contains("aborted via keyboard"),
              !output.contains("failed to communicate with card") else { return nil }
        let regions = rows(in: output)
        guard let csn = regions.first(where: { $0.address == 0 }),
              csn.bytes.map({ String(format: "%02X", $0) }).joined(separator: " ") == expectedCSN.uppercased(),
              regions.contains(where: { $0.address > 0 }) else { return nil }
        let verifiedData = imageData.flatMap { data -> Data? in
            guard data.count >= 16, data.count <= 2048, data.count.isMultiple(of: 8),
                  regions.count == data.count / 8,
                  regions.allSatisfy({ region in
                      region.address < data.count / 8 &&
                      Array(data[(region.address * 8)..<(region.address * 8 + 8)]) == region.bytes
                  }) else { return nil }
            return data
        }
        let complete = verifiedData.flatMap { try? IClassImage(data: $0, expectedCSN: expectedCSN) } != nil &&
            !output.localizedCaseInsensitiveContains("failed") &&
            !output.localizedCaseInsensitiveContains("time out")
        return DeepCapture(id: UUID(), technology: "iCLASS / PicoPass",
                           physicalIdentifier: expectedCSN, commandID: DeviceCommand.iclassDump.id,
                           captureType: "Block memory", authenticated: nil, coverage: complete ? .complete : .partial,
                           regions: regions.sorted { $0.address < $1.address },
                           readerFamily: family, timestamp: date, rawOutput: output, imageData: verifiedData)
    }

    static func reportedCSN(in output: String) -> String? {
        guard output.contains("Tag memory"), output.contains("block#  | data"),
              let csn = rows(in: output).first(where: { $0.address == 0 }) else { return nil }
        return csn.bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    private static func rows(in output: String) -> [DeepCaptureRegion] {
        let pattern = #"^\s*(\d{1,3})/0x([0-9A-Fa-f]{2})\s*\|\s*((?:[0-9A-Fa-f]{2}\s+){7}[0-9A-Fa-f]{2})\s*\|"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var regions = [DeepCaptureRegion]()
        for line in output.split(whereSeparator: \.isNewline).map(String.init) {
            let clean = line.replacingOccurrences(of: "\u{001B}\\[[0-9;]*m", with: "", options: .regularExpression)
                .replacingOccurrences(of: #"^\[[+!#=]\]\s*"#, with: "", options: .regularExpression)
            let range = NSRange(clean.startIndex..., in: clean)
            guard let match = regex.firstMatch(in: clean, range: range),
                  let numberRange = Range(match.range(at: 1), in: clean),
                  let hexRange = Range(match.range(at: 2), in: clean),
                  let bytesRange = Range(match.range(at: 3), in: clean),
                  let address = Int(clean[numberRange]),
                  Int(clean[hexRange], radix: 16) == address,
                  regions.allSatisfy({ $0.address != address }) else { continue }
            let bytes = clean[bytesRange].split(whereSeparator: \.isWhitespace).compactMap { UInt8($0, radix: 16) }
            guard bytes.count == 8 else { continue }
            regions.append(DeepCaptureRegion(address: address, bytes: bytes))
        }
        return regions
    }
}
