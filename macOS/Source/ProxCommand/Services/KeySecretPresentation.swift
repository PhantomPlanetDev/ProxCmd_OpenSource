import Foundation
import Observation

@MainActor
@Observable
final class KeySecretPresentation {
    private(set) var value: String?
    private(set) var errorMessage: String?

    var accessibilityState: String { value == nil ? "Key hidden" : "Key revealed" }

    func reveal(_ entry: KeyVaultEntry, in vault: KeyVault) {
        do { value = try vault.reveal(entry); errorMessage = nil }
        catch { value = nil; errorMessage = "The saved key could not be opened. Check Keychain access." }
    }

    func hide() { value = nil }

    func copy(_ entry: KeyVaultEntry, in vault: KeyVault, write: (String) -> Void) {
        do { write(try vault.reveal(entry)); errorMessage = nil }
        catch { errorMessage = "The saved key could not be copied. Check Keychain access." }
    }
}
