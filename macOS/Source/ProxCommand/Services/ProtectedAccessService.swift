import Foundation
import Observation

@MainActor
@Observable
final class ProtectedAccessService {
    private(set) var result: ProtectedReadResult?
    private(set) var errorMessage: String?
    private(set) var active = false

    func read(entry: KeyVaultEntry, vault: KeyVault, connection: ConnectionModel) async {
        guard !active, let scan = connection.scanResult, let information = connection.cardRead.result else {
            errorMessage = "Scan and read the current iCLASS card first."
            return
        }
        active = true
        result = nil
        errorMessage = nil
        do {
            let key = try vault.reveal(entry)
            let command = try ProtectedReadCommand(scan: scan, information: information,
                                                   entry: entry, keyHex: key)
            result = try await connection.executeProtectedRead(command)
        } catch {
            errorMessage = error.localizedDescription
        }
        active = false
    }

    func clear() {
        result = nil
        errorMessage = nil
    }
}
