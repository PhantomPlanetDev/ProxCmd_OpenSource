import Foundation
import Observation

enum QuickReadLeaveState {
    case clear
    case unsaved
    case active
}

@MainActor
@Observable
final class QuickReadSession {
    static let helpText = "Quick Read creates a temporary record. Emulation requires a compatible payload. The record is not saved automatically."
    private(set) var isOpen = false
    private(set) var card: SavedCard?
    private(set) var scan: ScanResult?
    private(set) var saved = false
    private(set) var message: String?
    private var savedCardID: UUID?
    private var awaitingScan = false
    private var awaitingRead = false

    var needsLeaveWarning: Bool { isOpen && card != nil && !saved }

    func leaveState(emulationState: EmulationState) -> QuickReadLeaveState {
        if emulationState != .idle { return .active }
        return needsLeaveWarning ? .unsaved : .clear
    }

    func open() {
        isOpen = true
        card = nil
        scan = nil
        saved = false
        savedCardID = nil
        message = nil
        awaitingScan = false
        awaitingRead = false
    }

    func scan(_ frequency: ScanFrequency, connection: ConnectionModel) {
        guard isOpen, connection.canExecute else { return }
        card = nil
        scan = nil
        saved = false
        savedCardID = nil
        message = "Scanning…"
        awaitingScan = true
        awaitingRead = false
        connection.execute(frequency == .hf ? .hfSearch : .lfSearch)
    }

    func advance(connection: ConnectionModel) {
        guard isOpen, connection.activeCommand == nil else { return }
        if awaitingScan {
            awaitingScan = false
            guard let result = connection.scanResult else {
                message = connection.errorMessage ?? "Scan could not be completed."
                return
            }
            scan = result
            guard result.detection == .detected else {
                message = result.detection == .notDetected ? "No card detected." : "Card could not be identified."
                return
            }
            guard connection.canReadCard else {
                message = "This credential cannot be read for emulation."
                return
            }
            awaitingRead = true
            message = "Reading…"
            connection.readCard()
            return
        }
        if awaitingRead {
            awaitingRead = false
            guard let scan, let current = connection.scanResult,
                  scan.frequency == current.frequency,
                  scan.technology == current.technology,
                  scan.primaryIdentifier == current.primaryIdentifier,
                  scan.rawOutput == current.rawOutput else {
                message = "Card changed. Scan again."
                return
            }
            if connection.hidRead.isReading { return }
            if let read = connection.hidRead.result, connection.hidRead.message == nil {
                card = SavedCard(id: UUID(), name: "HID Prox", identity: PhysicalCardIdentity(
                    technology: "T5577", frequency: .lf, identifier: read.physicalTrace),
                    readInformation: nil, basicReadInformation: nil, hidReadInformation: read,
                    scanRawOutput: scan.rawOutput, readRawOutput: read.rawOutput,
                    createdAt: Date(), lastSeenAt: Date())
            } else if let read = connection.basicRead.result, connection.basicRead.message == nil {
                card = SavedCard(id: UUID(), name: read.technology, identity: PhysicalCardIdentity(
                    technology: read.technology, frequency: read.frequency, identifier: read.identifier),
                    readInformation: nil, basicReadInformation: read, scanRawOutput: scan.rawOutput,
                    readRawOutput: read.rawOutput, createdAt: Date(), lastSeenAt: Date())
            } else if let read = connection.cardRead.result, connection.cardRead.message == nil,
                      let csn = read.csn {
                card = SavedCard(id: UUID(), name: read.technology ?? "iCLASS / PicoPass",
                    identity: PhysicalCardIdentity(technology: "iCLASS / PicoPass", frequency: .hf, identifier: csn),
                    readInformation: read, scanRawOutput: scan.rawOutput,
                    readRawOutput: read.rawOutput, createdAt: Date(), lastSeenAt: Date())
            } else {
                message = connection.hidRead.message ?? connection.basicRead.message ??
                    connection.cardRead.message ?? "Card could not be read."
                return
            }
            message = card.flatMap { EmulationCompatibility.reason(for: $0) }
        }
    }

    @discardableResult
    func save(name: String, formFactor: String, customFormFactor: String, library: CardLibrary) throws -> SavedCard {
        guard let scan, let card else { throw CardLibraryError.incompleteIdentity }
        if saved, let savedCardID, let existing = library.cards.first(where: { $0.id == savedCardID }) {
            return existing
        }
        let savedCard: SavedCard
        if let information = card.basicReadInformation {
            savedCard = try library.save(name: name, formFactor: formFactor,
                                         customFormFactor: customFormFactor, scan: scan, information: information)
        } else if let information = card.readInformation {
            savedCard = try library.save(name: name, formFactor: formFactor,
                                         customFormFactor: customFormFactor, scan: scan, information: information)
        } else if let information = card.hidReadInformation {
            savedCard = try library.save(name: name, formFactor: formFactor,
                                         customFormFactor: customFormFactor, scan: scan, information: information)
        } else {
            throw CardLibraryError.incompleteIdentity
        }
        saved = true
        savedCardID = savedCard.id
        return savedCard
    }

    func close() {
        isOpen = false
        card = nil
        scan = nil
        saved = false
        savedCardID = nil
        message = nil
        awaitingScan = false
        awaitingRead = false
    }
}
