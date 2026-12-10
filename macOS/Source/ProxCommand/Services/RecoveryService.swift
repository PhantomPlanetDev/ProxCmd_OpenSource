import Foundation
import Observation

@MainActor
@Observable
final class RecoveryService {
    private(set) var result: RecoveryResult?
    private(set) var errorMessage: String?
    private(set) var active = false

    func check(method: RecoveryMethod, dictionary: KeyDictionary,
               keys: KeysLibrary, connection: ConnectionModel) async {
        guard !active, let scan = connection.scanResult else {
            errorMessage = "Scan a compatible card first."
            return
        }
        active = true
        result = nil
        errorMessage = nil
        do {
            let file = try keys.fileURL(for: dictionary)
            let command = try RecoveryCommand(method: method, dictionary: dictionary,
                                              fileURL: file, scan: scan)
            result = try await connection.executeRecovery(command)
        } catch {
            errorMessage = error.localizedDescription
        }
        active = false
    }

    func cancel(connection: ConnectionModel) {
        if !connection.cancelRecovery() {
            errorMessage = "The check could not be interrupted. Disconnect the device if needed."
        }
    }

    func save(_ key: RecoveredKey, from result: RecoveryResult, vault: KeyVault) throws {
        guard result.outcome == .found || result.outcome == .partial,
              result.keys.contains(key), key.verified else { throw RecoveryCommandError.unsupportedCard }
        _ = try vault.add(name: result.technology.rawValue + " key", hex: key.hex,
                          technology: result.technology, role: key.role,
                          physicalIdentifier: result.associatedPhysicalIdentifier,
                          application: key.application, sector: key.sector,
                          origin: .recovered, method: result.method.rawValue,
                          verified: key.verified, iclassMode: result.iclassMode)
    }
}
