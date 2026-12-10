import Foundation
import Observation

@MainActor
@Observable
final class SecurityService {
    private(set) var lastResult: SecurityCheckResult?
    private(set) var history: [SecurityCheckRecord] = []
    private(set) var errorMessage: String?
    private let historyStore: SecurityCheckHistoryStore
    let vault: KeyVault
    private(set) var matchedEntry: KeyVaultEntry?
    private(set) var dictionaryName: String?

    convenience init() {
        self.init(historyStore: SecurityCheckHistoryStore())
    }

    init(historyStore: SecurityCheckHistoryStore, vault: KeyVault? = nil) {
        self.historyStore = historyStore
        self.vault = vault ?? KeyVault()
        history = (try? historyStore.load()) ?? []
    }

    func clearCurrentResult() {
        lastResult = nil
        matchedEntry = nil
        dictionaryName = nil
        errorMessage = nil
    }

    func checkKeys(using dictionary: KeyDictionary, connection: ConnectionModel,
                   keys: KeysLibrary, library: CardLibrary) {
        guard let scan = connection.scanResult, scan.detection == .detected,
              scan.technology == "iCLASS / PicoPass",
              let csn = scan.primaryIdentifier,
              connection.cardRead.result?.csn == csn,
              connection.cardRead.message == nil else {
            errorMessage = "Read the current iCLASS card before checking keys."
            return
        }
        do {
            let url = try keys.fileURL(for: dictionary)
            let command = try SecurityCommand(dictionary: dictionary, fileURL: url)
            let identity = PhysicalCardIdentity(technology: "iCLASS / PicoPass", frequency: .hf, identifier: csn)
            let cardID = library.cards.first(where: { $0.identity == identity })?.id
            connection.onSecurityResult = { [weak self] result in
                self?.handle(result, dictionary: dictionary, cardID: cardID)
            }
            try connection.runSecurityCheck(command, expectedCSN: csn)
            lastResult = nil
            matchedEntry = nil
            dictionaryName = nil
            errorMessage = nil
        } catch { errorMessage = error.localizedDescription }
    }

    private func handle(_ result: SecurityCheckResult, dictionary: KeyDictionary,
                        cardID: UUID?) {
        lastResult = result
        matchedEntry = nil
        dictionaryName = dictionary.name
        do {
            let associatedCardID: UUID? = result.outcome == .cardChanged || result.csn == nil ? nil : cardID
            if case .matched(let key) = result.outcome, let csn = result.csn {
                matchedEntry = try vault.add(name: "Matched iCLASS key", hex: key, technology: .iclass,
                                  role: .other, physicalIdentifier: csn, cardID: associatedCardID,
                                  origin: .dictionary, method: "iCLASS dictionary check", verified: true, iclassMode: result.iclassMode)
            }
            _ = try historyStore.save(result, cardID: associatedCardID, matchedKeyDictionaryID: nil)
            history = try historyStore.load()
            errorMessage = nil
        } catch { errorMessage = error.localizedDescription }
    }
}
