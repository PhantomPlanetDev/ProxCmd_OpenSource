import Foundation

enum CardLibraryError: LocalizedError {
    case missingName
    case missingFormFactor
    case missingCustomFormFactor
    case invalidCustomFormFactor
    case incompleteIdentity
    case duplicateName

    var errorDescription: String? {
        switch self {
        case .missingName: "Enter a card name."
        case .missingFormFactor: "Select a tag type."
        case .missingCustomFormFactor: "Enter a custom tag type."
        case .invalidCustomFormFactor: "Enter a specific custom tag type."
        case .incompleteIdentity: "The scanned card identity is incomplete."
        case .duplicateName: "A Library item already has that name. Choose another name."
        }
    }
}

