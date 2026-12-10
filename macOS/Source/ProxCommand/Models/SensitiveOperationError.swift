import Foundation

enum SensitiveOperationError: LocalizedError {
    case interrupted
    var errorDescription: String? { CommandOutputSensitivity.secret.failureMessage }
}
