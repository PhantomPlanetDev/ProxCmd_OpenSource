import Foundation

enum LibraryRelationshipKind: String, Codable, CaseIterable {
    case original = "Original"
    case clone = "Clone"
    case backup = "Backup"
    case testTag = "Test Tag"
    case sameCredential = "Same Credential"
}

struct LibraryRelationship: Codable, Identifiable, Equatable {
    let id: UUID
    let kind: LibraryRelationshipKind
    let relatedCardID: UUID
    let createdAt: Date
}

struct LibraryRecordDetails: Codable, Equatable {
    var notes: String = ""
    var relationships: [LibraryRelationship] = []
}
