import Foundation

enum ComparisonAssessment: String {
    case same = "Same"
    case different = "Different"
    case unavailable = "Unavailable"
    case onlyFirst = "Only First"
    case onlySecond = "Only Second"
}

struct CardComparisonField: Identifiable {
    let id: String
    let group: String
    let name: String
    let left: String?
    let right: String?
    let assessment: ComparisonAssessment
}

struct CardComparison {
    let fields: [CardComparisonField]
    var coverageSummary: String? = nil
    var hasComparableInformation: Bool { fields.contains { $0.assessment == .same || $0.assessment == .different } }
}
