import CryptoKit
import Foundation

struct T5577Snapshot: Equatable {
    let chipType: String
    let modulation: String
    let bitRate: String
    let downlinkMode: String
    let page0: [UInt32]
    let page1: [UInt32]
    let rawDetectOutput: String
    let rawDumpOutput: String

    var configuration: String { String(format: "%08X", page0[0]) }
    var trace: String {
        String(format: "%08X %08X", page1[1], page1[2])
    }
    var identity: PhysicalCardIdentity {
        PhysicalCardIdentity(technology: "T5577", frequency: .lf, identifier: trace)
    }
    var fingerprint: String {
        SHA256.hash(data: backupData).map { String(format: "%02x", $0) }.joined()
    }
    var backupData: Data {
        var data = Data()
        for word in page0 + page1 {
            data.append(contentsOf: withUnsafeBytes(of: word.bigEndian, Array.init))
        }
        return data
    }
    var rawOutput: String { rawDetectOutput + "\n" + rawDumpOutput }

    func replacingDataBlock1(with value: UInt32) -> T5577Snapshot {
        var words = page0
        words[1] = value
        return T5577Snapshot(chipType: chipType, modulation: modulation, bitRate: bitRate,
                             downlinkMode: downlinkMode, page0: words, page1: page1,
                             rawDetectOutput: "", rawDumpOutput: "")
    }
}

enum T5577SnapshotError: LocalizedError, Equatable {
    case unsupportedTarget
    case protectedTarget
    case incompleteBackup
    case uncertainIdentity

    var errorDescription: String? {
        switch self {
        case .unsupportedTarget: "A compatible T5577 target was not identified."
        case .protectedTarget: "Password-protected T5577 targets are not supported."
        case .incompleteBackup: "The complete T5577 memory could not be read. No write is available."
        case .uncertainIdentity: "This T5577 has no usable traceability evidence for target rechecking."
        }
    }
}
