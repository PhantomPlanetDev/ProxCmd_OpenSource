import Foundation

struct SecurityCheckRecord: Codable, Identifiable {
    let id: UUID
    let createdAt: Date
    let csn: String?
    let cardID: UUID?
    let dictionaryID: UUID
    let dictionaryHash: String
    let outcome: String
    let matchedKeyDictionaryID: UUID?
    var iclassMode: IClassKeyCheckMode? = nil
}
