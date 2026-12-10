import Foundation
import Observation

@MainActor
@Observable
final class EmulationService {
    private(set) var activeCardID: UUID?
    private(set) var activeCardName: String?
    private(set) var errorMessage: String?

    func isAvailable(for card: SavedCard, connection: ConnectionModel, image: IClassImage? = nil) -> Bool {
        guard let command = EmulationCompatibility.command(for: card, image: image) else { return false }
        return connection.operationProfile?.permits(.emulate) == true &&
            connection.deviceProfile?.capabilities.contains(
            command.requiredCapability) == true
    }

    func unavailableReason(for card: SavedCard, connection: ConnectionModel, image: IClassImage? = nil) -> String? {
        if let reason = EmulationCompatibility.reason(for: card, image: image) { return reason }
        guard isAvailable(for: card, connection: connection, image: image) else {
            return "Connect a device that supports this credential's emulation."
        }
        return nil
    }

    func start(_ card: SavedCard, connection: ConnectionModel, image: IClassImage? = nil) {
        guard isAvailable(for: card, connection: connection, image: image), connection.canExecute else {
            errorMessage = unavailableReason(for: card, connection: connection, image: image) ?? "Finish the current operation before emulating."
            return
        }
        do {
            guard let command = EmulationCompatibility.command(for: card, image: image) else {
                errorMessage = EmulationCompatibility.reason(for: card, image: image)
                return
            }
            try connection.startEmulation(command)
            activeCardID = card.id
            activeCardName = card.name
            errorMessage = nil
        } catch { errorMessage = "Emulation could not be started. Check the device connection." }
    }

    func stop(connection: ConnectionModel) {
        do {
            try connection.stopEmulation()
            errorMessage = nil
        } catch { errorMessage = "Emulation could not be stopped. Disconnect the device." }
    }

    func refresh(connection: ConnectionModel) {
        if connection.emulationState == .idle {
            activeCardID = nil
            activeCardName = nil
        }
    }
}
