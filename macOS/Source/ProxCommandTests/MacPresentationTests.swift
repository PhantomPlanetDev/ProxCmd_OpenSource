import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct MacPresentationTests {
    @Test func comparisonColumnsFitNarrowAndWideWorkspaces() {
        for width: CGFloat in [320, 350, 600, 860, 1200] {
            let columns = ComparisonColumnWidths(availableWidth: width)
            #expect(columns.total == width)
            #expect(abs(columns.field + columns.value * 2 + columns.result + 30 - width) < 0.001)
            #expect(columns.value > 40)
            #expect(columns.field > 0)
            #expect(columns.result > 0)
        }
    }

    @Test func differencesFilterPreservesOrderingAndMissingSideEvidence() {
        let fields = [
            field("same", .same), field("changed", .different), field("unknown", .unavailable),
            field("left", .onlyFirst), field("right", .onlySecond)
        ]
        let comparison = CardComparison(fields: fields, coverageSummary: "Partial coverage")
        #expect(ComparisonPresentation.fields(comparison, differencesOnly: false).map(\.id) == fields.map(\.id))
        #expect(ComparisonPresentation.fields(comparison, differencesOnly: true).map(\.id) == ["changed", "left", "right"])
        #expect(comparison.fields.count == 5)
        #expect(comparison.coverageSummary == "Partial coverage")
        #expect(comparison.hasComparableInformation)
    }

    @Test func unavailableValuesAreNotInventedDifferences() {
        let result = CardComparison(fields: [field("unknown", .unavailable)])
        #expect(ComparisonPresentation.fields(result, differencesOnly: true).isEmpty)
        #expect(!result.hasComparableInformation)
    }

    private func field(_ id: String, _ assessment: ComparisonAssessment) -> CardComparisonField {
        CardComparisonField(id: id, group: "Identity", name: id,
                            left: assessment == .onlySecond || assessment == .unavailable ? nil : "A",
                            right: assessment == .onlyFirst || assessment == .unavailable ? nil : "B",
                            assessment: assessment)
    }
}
