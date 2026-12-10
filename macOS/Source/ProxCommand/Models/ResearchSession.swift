import Foundation

enum ResearchReferenceKind: String, Codable {
    case card
    case capture
    case dump
    case snapshot
    case backup
    case comparison
    case key
    case terminalLog
}

struct ResearchReference: Codable, Identifiable, Equatable {
    let id: UUID
    let kind: ResearchReferenceKind
    let resourceID: String
    let label: String
    let linkedAt: Date
}

struct ResearchSession: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var notes: String
    let createdAt: Date
    var updatedAt: Date
    var references: [ResearchReference]
}
