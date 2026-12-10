import Foundation

enum T5577Command: Equatable {
    case detect
    case dump
    case verifyCredential
    case writeDataBlock1(UInt32)
    case restorePage0Block(Int, UInt32)

    var risk: CommandRisk {
        switch self {
        case .detect, .dump, .verifyCredential: .readOnly
        case .writeDataBlock1, .restorePage0Block: .write
        }
    }

    var clientCommand: String {
        switch self {
        case .detect: "lf t55xx detect"
        case .dump: "lf t55xx dump --ns"
        case .verifyCredential: "lf search"
        case .writeDataBlock1(let word):
            String(format: "lf t55xx write -b 1 -d %08X --verify", word)
        case .restorePage0Block(let block, let word):
            String(format: "lf t55xx write -b %d -d %08X --verify", block, word)
        }
    }
}
