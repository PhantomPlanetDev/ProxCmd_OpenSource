import Foundation

nonisolated enum CommandOutputSensitivity {
    case ordinary
    case secret

    var failureMessage: String {
        "The key operation stopped. Check the reader connection and try again. Sensitive output is kept out of Terminal logs."
    }
}

enum IClassKeyCheckMode: String, Codable, CaseIterable, Identifiable {
    case standard
    case elite

    var id: String { rawValue }
    var title: String { self == .elite ? "Elite · Debit key" : "Standard · Debit key" }
    var commandOption: String { self == .elite ? " --elite" : "" }
}
