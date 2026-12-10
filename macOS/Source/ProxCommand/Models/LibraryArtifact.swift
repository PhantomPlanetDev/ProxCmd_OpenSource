import Foundation

enum LibraryArtifactKind: String, Codable, CaseIterable {
    case snapshot
    case dump
    case capture
    case backup

    var displayName: String {
        switch self {
        case .snapshot: "Snapshot"
        case .dump: "Dump"
        case .capture: "Capture"
        case .backup: "Backup"
        }
    }
}

struct LibraryArtifact: Codable, Identifiable, Equatable {
    let id: UUID
    let cardID: UUID
    let kind: LibraryArtifactKind
    let name: String
    let createdAt: Date
    let technology: String
    let frequency: ScanFrequency
    let physicalIdentifier: String
    let sourceArtifactID: UUID?
    let sourceFileName: String?
    let fileName: String
    let byteCount: Int
    let sha256: String
    let restoreVerified: Bool
}
