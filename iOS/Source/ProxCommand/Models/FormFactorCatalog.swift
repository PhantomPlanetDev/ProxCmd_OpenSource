import Foundation

enum FormFactorCatalog {
    static let builtIn = ["Card", "Fob", "Sticker"]
    static let other = "Other"
    static let all = "All"

    static func custom(in cards: [SavedCard]) -> [String] {
        var values: [String: String] = [:]
        for card in cards {
            guard let value = card.formFactor?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty,
                  !builtIn.contains(where: { $0.caseInsensitiveCompare(value) == .orderedSame }),
                  value.caseInsensitiveCompare(other) != .orderedSame,
                  value.caseInsensitiveCompare(all) != .orderedSame else { continue }
            let key = value.lowercased()
            if values[key] == nil { values[key] = value }
        }
        return values.values.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    static func choices(in cards: [SavedCard]) -> [String] {
        builtIn + custom(in: cards) + [other]
    }

    static func filters(in cards: [SavedCard]) -> [String] {
        [all] + builtIn + custom(in: cards)
    }

    static func resolve(selection: String, customValue: String, cards: [SavedCard]) throws -> String {
        let selected = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !selected.isEmpty else { throw CardLibraryError.missingFormFactor }
        let candidate = selected.caseInsensitiveCompare(other) == .orderedSame
            ? customValue.trimmingCharacters(in: .whitespacesAndNewlines)
            : selected
        guard !candidate.isEmpty else { throw CardLibraryError.missingCustomFormFactor }
        guard candidate.caseInsensitiveCompare(other) != .orderedSame,
              candidate.caseInsensitiveCompare(all) != .orderedSame else {
            throw CardLibraryError.invalidCustomFormFactor
        }
        if let builtIn = builtIn.first(where: { $0.caseInsensitiveCompare(candidate) == .orderedSame }) {
            return builtIn
        }
        if let existing = custom(in: cards).first(where: { $0.caseInsensitiveCompare(candidate) == .orderedSame }) {
            return existing
        }
        return candidate
    }

    static func matches(_ card: SavedCard, filter: String) -> Bool {
        filter == all || card.formFactor?.caseInsensitiveCompare(filter) == .orderedSame
    }
}
