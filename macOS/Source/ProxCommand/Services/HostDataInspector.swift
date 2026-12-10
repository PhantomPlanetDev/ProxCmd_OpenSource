import CryptoKit
import Foundation

enum HostDataInspectorError: LocalizedError {
    case invalidHex
    case tooLarge

    var errorDescription: String? {
        switch self {
        case .invalidHex: "Enter complete hexadecimal byte pairs."
        case .tooLarge: "The selected data exceeds 32 MB."
        }
    }
}

struct HostDataSummary {
    let byteCount: Int
    let sha256: String
    let hexPreview: String
    let textPreview: String
}

enum HostDataInspector {
    static func decodeHex(_ input: String) throws -> Data {
        let compact = input.filter { !$0.isWhitespace && $0 != ":" }
        guard !compact.isEmpty, compact.count.isMultiple(of: 2), compact.count <= 2 * 32 * 1024 * 1024,
              compact.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else {
            throw HostDataInspectorError.invalidHex
        }
        var bytes = Data()
        bytes.reserveCapacity(compact.count / 2)
        var index = compact.startIndex
        while index < compact.endIndex {
            let next = compact.index(index, offsetBy: 2)
            guard let byte = UInt8(compact[index..<next], radix: 16) else { throw HostDataInspectorError.invalidHex }
            bytes.append(byte)
            index = next
        }
        return bytes
    }

    static func inspect(_ data: Data) throws -> HostDataSummary {
        guard data.count <= 32 * 1024 * 1024 else { throw HostDataInspectorError.tooLarge }
        let preview = data.prefix(256)
        return HostDataSummary(
            byteCount: data.count,
            sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
            hexPreview: preview.map { String(format: "%02X", $0) }.joined(separator: " "),
            textPreview: preview.map { (32...126).contains($0) ? String(UnicodeScalar($0)) : "." }.joined()
        )
    }
}
