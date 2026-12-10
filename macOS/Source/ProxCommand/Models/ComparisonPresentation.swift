import Foundation

struct ComparisonColumnWidths {
    let field: CGFloat
    let value: CGFloat
    let result: CGFloat
    let total: CGFloat

    init(availableWidth: CGFloat) {
        total = max(320, availableWidth)
        field = min(150, total * 0.23)
        result = min(94, total * 0.16)
        value = (total - field - result - 30) / 2
    }
}

enum ComparisonPresentation {
    static func fields(_ result: CardComparison, differencesOnly: Bool) -> [CardComparisonField] {
        result.fields.filter {
            !differencesOnly || $0.assessment == .different || $0.assessment == .onlyFirst || $0.assessment == .onlySecond
        }
    }
}
