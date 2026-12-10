import Foundation

struct IClassImage: Equatable {
    let data: Data
    let csn: String

    init(data: Data, expectedCSN: String) throws {
        guard data.count == 256,
              data[12] & 0x10 != 0, data[13] & 0xA0 == 0,
              data[8] >= 5, data[8] <= 31,
              data.prefix(8).map({ String(format: "%02X", $0) }).joined() ==
                expectedCSN.replacingOccurrences(of: " ", with: "").uppercased(),
              !data[24..<32].allSatisfy({ $0 == 0xFF }),
              !data[24..<32].allSatisfy({ $0 == 0 }) else {
            throw IClassImageError.incompatible
        }
        self.data = data
        csn = data.prefix(8).map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    static func importData(_ data: Data, expectedCSN: String) throws -> Self {
        if data.count == 256 { return try Self(data: data, expectedCSN: expectedCSN) }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["FileType"] as? String == "iclass",
              let blocks = json["blocks"] as? [String: String], blocks.count == 32 else {
            throw IClassImageError.incompatible
        }
        var bytes = Data()
        for address in 0..<32 {
            guard let text = blocks[String(address)], let block = hexBytes(text), block.count == 8 else {
                throw IClassImageError.incompatible
            }
            bytes.append(contentsOf: block)
        }
        return try Self(data: bytes, expectedCSN: expectedCSN)
    }

    static func hexBytes(_ value: String) -> [UInt8]? {
        let clean = value.filter { !$0.isWhitespace }
        guard clean.count.isMultiple(of: 2), clean.allSatisfy(\.isHexDigit) else { return nil }
        let chars = Array(clean)
        return stride(from: 0, to: chars.count, by: 2).compactMap { UInt8(String(chars[$0...$0 + 1]), radix: 16) }
    }
}

enum IClassImageError: LocalizedError {
    case incompatible
    var errorDescription: String? {
        "A matching 256-byte iCLASS 2K image with debit authentication data is required. Import an original Iceman BIN or JSON dump, or use Read Card → Capture More Data."
    }
}
