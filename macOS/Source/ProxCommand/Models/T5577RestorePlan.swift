import Foundation

struct T5577RestoreBlock: Equatable {
    let index: Int
    let value: UInt32
}

struct T5577RestorePlan {
    let backup: NamedT5577Backup
    let beforeFingerprint: String
    let expectedData: Data
    let blocks: [T5577RestoreBlock]

    static func prepare(backup: NamedT5577Backup, bytes: Data,
                        target: T5577Snapshot) throws -> Self {
        guard bytes.count == 48, target.chipType == backup.chipType,
              target.identity.identifier == backup.physicalIdentifier,
              target.configuration != "00000000" else {
            throw NamedT5577BackupError.incompatibleTarget
        }
        let words = stride(from: 0, to: 48, by: 4).map { offset in
            bytes[offset..<offset + 4].reduce(UInt32.zero) { ($0 << 8) | UInt32($1) }
        }
        guard words[0] != 0, words[7] == target.page0[7],
              Array(words[8..<12]) == target.page1,
              String(format: "%08X %08X", words[9], words[10]) == backup.physicalIdentifier,
              String(format: "%08X", words[0]) == backup.configuration else {
            throw NamedT5577BackupError.incompatibleTarget
        }
        let changed = (1...6).filter { words[$0] != target.page0[$0] }
            .map { T5577RestoreBlock(index: $0, value: words[$0]) }
        let configuration = words[0] == target.page0[0] ? [] : [T5577RestoreBlock(index: 0, value: words[0])]
        return Self(backup: backup, beforeFingerprint: target.fingerprint,
                    expectedData: bytes, blocks: changed + configuration)
    }

    func verify(_ snapshot: T5577Snapshot) -> Bool {
        snapshot.identity.identifier == backup.physicalIdentifier && snapshot.backupData == expectedData
    }
}
