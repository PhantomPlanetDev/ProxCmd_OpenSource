import Foundation

enum KeyRole: String, Codable, CaseIterable {
    case keyA = "Key A"
    case keyB = "Key B"
    case password = "Password"
    case masterKey = "Master Key"
    case applicationKey = "Application Key"
    case other = "Key"
}

enum KeyOrigin: String, Codable {
    case manual
    case dictionary
    case recovered
    case generated
}

struct KeyVaultEntry: Codable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let technology: KeyFamily
    let physicalIdentifier: String?
    let cardID: UUID?
    let application: String?
    let sector: Int?
    let block: Int?
    let role: KeyRole
    let origin: KeyOrigin
    let recoveryMethod: String?
    let verified: Bool
    let keyByteCount: Int
    let createdAt: Date
    let recoveredAt: Date?
    var lastSuccessfulUse: Date?
    var iclassMode: IClassKeyCheckMode? = nil

    var permitsStandardIClassRead: Bool {
        technology == .iclass && keyByteCount == 8 && iclassMode != .elite
    }
}
