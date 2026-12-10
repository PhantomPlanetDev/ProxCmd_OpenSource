import Foundation

enum CaptureFormat: String, Codable {
    case opaque
    case numericSamples
}

struct CaptureRecord: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    let sourceFileName: String
    let importedAt: Date
    let byteCount: Int
    let sha256: String
    let format: CaptureFormat
    var linkedCardID: UUID?
}

enum NumericSampleParser {
    static func parse(_ data: Data) -> [Int]? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.split(whereSeparator: \.isNewline)
        guard !lines.isEmpty, lines.count <= 65_536 else { return nil }
        var samples: [Int] = []
        for line in lines {
            let value = line.trimmingCharacters(in: .whitespaces)
            guard let sample = Int(value), (-32768...32767).contains(sample) else { return nil }
            samples.append(sample)
        }
        return samples
    }
}
