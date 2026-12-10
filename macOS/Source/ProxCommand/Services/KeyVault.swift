import Foundation
import Observation

@MainActor
@Observable
final class KeyVault {
    private(set) var entries: [KeyVaultEntry] = []
    private(set) var errorMessage: String?
    private let store: KeyVaultStore

    convenience init() {
        self.init(store: KeyVaultStore())
    }

    init(store: KeyVaultStore) {
        self.store = store
        reload()
    }

    func reload() {
        do {
            entries = try store.load()
            errorMessage = nil
        } catch { errorMessage = error.localizedDescription }
    }

    @discardableResult
    func add(name: String, hex: String, technology: KeyFamily, role: KeyRole,
             physicalIdentifier: String? = nil, cardID: UUID? = nil,
             application: String? = nil, sector: Int? = nil, block: Int? = nil,
             origin: KeyOrigin = .manual, method: String? = nil,
             verified: Bool = false, date: Date = .now, iclassMode: IClassKeyCheckMode? = nil) throws -> KeyVaultEntry {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHex = hex.filter { !$0.isWhitespace }
        guard iclassMode == nil || technology == .iclass, !cleanName.isEmpty, cleanHex.count.isMultiple(of: 2),
              technology.allowedKeyByteCounts.contains(cleanHex.count / 2),
              cleanHex.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }),
              let data = Data(hexString: cleanHex) else { throw KeyVaultStoreError.invalidKey }
        let entry = KeyVaultEntry(id: UUID(), name: cleanName, technology: technology,
                                  physicalIdentifier: physicalIdentifier, cardID: cardID,
                                  application: application, sector: sector, block: block,
                                  role: role, origin: origin, recoveryMethod: method,
                                  verified: verified, keyByteCount: data.count,
                                  createdAt: date, recoveredAt: origin == .recovered ? date : nil,
                                  lastSuccessfulUse: nil, iclassMode: iclassMode)
        try store.save(entry, secret: data)
        reload()
        return entry
    }

    func reveal(_ entry: KeyVaultEntry) throws -> String {
        try store.secret(for: entry).map { String(format: "%02X", $0) }.joined()
    }

    func delete(_ entry: KeyVaultEntry) throws {
        try store.delete(entry)
        reload()
    }
}

private extension Data {
    init?(hexString: String) {
        self.init(capacity: hexString.count / 2)
        var position = hexString.startIndex
        while position < hexString.endIndex {
            let end = hexString.index(position, offsetBy: 2)
            guard let byte = UInt8(hexString[position..<end], radix: 16) else { return nil }
            append(byte)
            position = end
        }
    }
}
