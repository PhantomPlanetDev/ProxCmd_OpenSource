import Foundation

enum SecurityCheckOutcome: Equatable {
    case matched(String)
    case noMatch
    case unknown
    case cardChanged
}

struct SecurityCheckResult {
    let outcome: SecurityCheckOutcome
    let csn: String?
    let dictionaryID: UUID
    let dictionaryHash: String
    let rawOutput: String
    var iclassMode: IClassKeyCheckMode = .standard
}
