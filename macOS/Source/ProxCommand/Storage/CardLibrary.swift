import Foundation
import Observation

@MainActor
@Observable
final class CardLibrary {
    private(set) var cards: [SavedCard] = []
    private(set) var errorMessage: String?
    private let store: CardLibraryStore
    private let artifactStore: LibraryArtifactStore
    private let captureStore: DeepCaptureStore
    private let detailsStore: LibraryRecordDetailsStore
    private let exchangeStore = LibraryExchangeStore()
    private let now: () -> Date
    var onNewCardSaved: ((SavedCard) -> Void)?
    var onFavoriteAdded: ((SavedCard) -> Void)?

    var formFactorChoices: [String] { FormFactorCatalog.choices(in: cards) }
    var formFactorFilters: [String] { FormFactorCatalog.filters(in: cards) }

    init(store: CardLibraryStore = CardLibraryStore(),
         artifactStore: LibraryArtifactStore? = nil,
         now: @escaping () -> Date = Date.init) {
        self.store = store
        self.artifactStore = artifactStore ?? LibraryArtifactStore(libraryRootURL: store.rootURL)
        self.captureStore = DeepCaptureStore(libraryRootURL: store.rootURL)
        self.detailsStore = LibraryRecordDetailsStore(libraryRootURL: store.rootURL)
        self.now = now
        reload()
    }

    @discardableResult
    func save(name: String, formFactor: String, customFormFactor: String = "",
              scan: ScanResult, profile: DeviceProfile? = nil) throws -> SavedCard {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { throw CardLibraryError.missingName }
        let resolvedFormFactor = try FormFactorCatalog.resolve(
            selection: formFactor, customValue: customFormFactor, cards: cards
        )
        guard scan.detection == .detected,
              let technology = scan.technology, !technology.isEmpty,
              let identifier = scan.primaryIdentifier, !identifier.isEmpty else {
            throw CardLibraryError.incompleteIdentity
        }
        let date = now()
        var card = SavedCard(id: UUID(), name: cleanName, formFactor: resolvedFormFactor,
                             identity: PhysicalCardIdentity(technology: technology, frequency: scan.frequency,
                                                            identifier: identifier),
                             scanRawOutput: scan.rawOutput, readRawOutput: "",
                             createdAt: date, lastSeenAt: date)
        card.provenance = DeviceProvenance.scanEvent(for: profile, at: date).map { [$0] }
        try store.save(card)
        reload()
        onNewCardSaved?(card)
        return card
    }

    @discardableResult
    func save(name: String, formFactor: String, customFormFactor: String = "",
              scan: ScanResult, information: IClassCardInfo, profile: DeviceProfile? = nil,
              capture: DeepCapture? = nil) throws -> SavedCard {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { throw CardLibraryError.missingName }
        let resolvedFormFactor = try FormFactorCatalog.resolve(
            selection: formFactor,
            customValue: customFormFactor,
            cards: cards
        )
        guard scan.detection == .detected,
              let technology = scan.technology,
              let identifier = scan.primaryIdentifier,
              information.csn == identifier else { throw CardLibraryError.incompleteIdentity }
        let identity = PhysicalCardIdentity(technology: technology, frequency: scan.frequency, identifier: identifier)
        let date = now()
        var card = SavedCard(id: UUID(), name: cleanName, formFactor: resolvedFormFactor, identity: identity,
                             readInformation: information, scanRawOutput: scan.rawOutput,
                             readRawOutput: information.rawOutput, createdAt: date, lastSeenAt: date)
        card.provenance = DeviceProvenance.readEvent(for: profile, at: date).map { [$0] }
        try store.save(card)
        if let capture {
            do {
                try captureStore.save(capture, for: card)
            } catch {
                try? store.discardNewRecord(card.id)
                throw error
            }
        }
        reload()
        onNewCardSaved?(card)
        return card
    }

    @discardableResult
    func save(name: String, formFactor: String, customFormFactor: String = "",
              scan: ScanResult, information: BasicCardInfo, profile: DeviceProfile? = nil) throws -> SavedCard {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { throw CardLibraryError.missingName }
        let resolvedFormFactor = try FormFactorCatalog.resolve(
            selection: formFactor, customValue: customFormFactor, cards: cards
        )
        guard scan.detection == .detected,
              scan.technology == information.technology,
              scan.frequency == information.frequency,
              scan.primaryIdentifier == information.identifier else { throw CardLibraryError.incompleteIdentity }
        let identity = PhysicalCardIdentity(technology: information.technology,
                                            frequency: information.frequency, identifier: information.identifier)
        let date = now()
        var card = SavedCard(id: UUID(), name: cleanName,
                             formFactor: resolvedFormFactor,
                             identity: identity,
                             readInformation: nil, basicReadInformation: information,
                             scanRawOutput: scan.rawOutput, readRawOutput: information.rawOutput,
                             createdAt: date, lastSeenAt: date)
        card.provenance = DeviceProvenance.readEvent(for: profile, at: date).map { [$0] }
        try store.save(card)
        reload()
        onNewCardSaved?(card)
        return card
    }

    @discardableResult
    func save(name: String, formFactor: String, customFormFactor: String = "",
              scan: ScanResult, information: HIDProxCardInfo, profile: DeviceProfile? = nil) throws -> SavedCard {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { throw CardLibraryError.missingName }
        let resolvedFormFactor = try FormFactorCatalog.resolve(
            selection: formFactor, customValue: customFormFactor, cards: cards
        )
        guard scan.detection == .detected, scan.technology == "HID Prox",
              scan.frequency == .lf, scan.observedCredential == information.observedCredential,
              information.physicalTrace.range(of: #"^[0-9A-F]{8} [0-9A-F]{8}$"#, options: .regularExpression) != nil else {
            throw CardLibraryError.incompleteIdentity
        }
        let identity = PhysicalCardIdentity(technology: "T5577", frequency: .lf,
                                            identifier: information.physicalTrace)
        let date = now()
        var card = SavedCard(id: UUID(), name: cleanName,
                             formFactor: resolvedFormFactor,
                             identity: identity, readInformation: nil, basicReadInformation: nil,
                             hidReadInformation: information, scanRawOutput: scan.rawOutput,
                             readRawOutput: information.rawOutput,
                             createdAt: date, lastSeenAt: date)
        card.provenance = DeviceProvenance.readEvent(for: profile, at: date).map { [$0] }
        try store.save(card)
        reload()
        onNewCardSaved?(card)
        return card
    }

    func cards(matchingFormFactor filter: String) -> [SavedCard] {
        cards.filter { FormFactorCatalog.matches($0, filter: filter) }
    }

    func search(_ query: String, formFactor: String, frequency: ScanFrequency?) -> [SavedCard] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return cards(matchingFormFactor: formFactor).filter { card in
            (frequency == nil || card.identity.frequency == frequency) &&
            (text.isEmpty || [card.name, card.identity.technology, card.identity.identifier,
                              card.formFactor ?? ""].contains { $0.localizedCaseInsensitiveContains(text) })
        }
    }

    func details(for cardID: UUID) throws -> LibraryRecordDetails {
        guard cards.contains(where: { $0.id == cardID }) else { throw LibraryArtifactError.invalidSource }
        return try detailsStore.load(for: cardID)
    }

    func saveDetails(_ details: LibraryRecordDetails, for cardID: UUID) throws {
        guard cards.contains(where: { $0.id == cardID }) else { throw LibraryArtifactError.invalidSource }
        guard details.relationships.allSatisfy({ relationship in
            relationship.relatedCardID != cardID && cards.contains(where: { $0.id == relationship.relatedCardID })
        }) else { throw LibraryArtifactError.invalidSource }
        try detailsStore.save(details, for: cardID)
    }

    func previewImport(from source: URL) throws -> SavedCard {
        try exchangeStore.preview(source)
    }

    func importRecord(_ preview: SavedCard) throws {
        _ = try exchangeStore.validated(preview)
        var card = SavedCard(id: UUID(), name: preview.name, formFactor: preview.formFactor,
                             isFavorite: preview.isFavorite, identity: preview.identity,
                             readInformation: preview.readInformation,
                             basicReadInformation: preview.basicReadInformation,
                             hidReadInformation: preview.hidReadInformation,
                             scanRawOutput: preview.scanRawOutput, readRawOutput: preview.readRawOutput,
                             createdAt: preview.createdAt, lastSeenAt: preview.lastSeenAt)
        card.provenance = preview.provenanceEvents + [DeviceProvenanceEvent(family: .unknown, role: .imported,
                                                                             timestamp: now(), sourceRecordID: preview.id)]
        try store.save(card)
        reload()
    }

    func exportRecord(_ card: SavedCard, to destination: URL) throws {
        try exchangeStore.export(card, to: destination)
    }

    func setFavorite(_ favorite: Bool, for cardID: UUID) throws {
        guard var card = cards.first(where: { $0.id == cardID }) else { throw LibraryArtifactError.invalidSource }
        let wasFavorite = card.isFavorite
        card.isFavorite = favorite
        try store.save(card)
        reload()
        if favorite && !wasFavorite { onFavoriteAdded?(card) }
    }

    func artifacts(for card: SavedCard) throws -> [LibraryArtifact] {
        try artifactStore.artifacts(for: card.id)
    }

    func deepCaptures(for card: SavedCard) throws -> [DeepCapture] {
        try captureStore.load(for: card)
    }

    func createSnapshot(for card: SavedCard, name: String) throws {
        _ = try artifactStore.createSnapshot(of: card, name: name)
    }

    func importDump(for card: SavedCard, from file: URL, name: String) throws {
        _ = try artifactStore.importDump(for: card, from: file, name: name)
    }

    func importCapture(for card: SavedCard, from file: URL, name: String) throws {
        _ = try artifactStore.importCapture(for: card, from: file, name: name)
    }

    func createBackup(for card: SavedCard, from dump: LibraryArtifact, name: String) throws {
        _ = try artifactStore.createBackup(for: card, from: dump, name: name)
    }

    func verifiedArtifactData(_ artifact: LibraryArtifact) throws -> Data {
        try artifactStore.verifiedData(for: artifact)
    }

    func artifactFileURL(for artifact: LibraryArtifact) -> URL {
        artifactStore.fileURL(for: artifact)
    }

    func savedSnapshot(for artifact: LibraryArtifact) throws -> SavedCard {
        guard artifact.kind == .snapshot else { throw LibraryArtifactError.invalidSource }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let card = try decoder.decode(SavedCard.self, from: artifactStore.verifiedData(for: artifact))
        guard card.id == artifact.cardID, card.identity.technology == artifact.technology,
              card.identity.frequency == artifact.frequency,
              card.identity.identifier == artifact.physicalIdentifier else {
            throw LibraryArtifactError.corrupted
        }
        return card
    }

    func compare(_ left: SavedCard, _ right: SavedCard,
                 leftDump: LibraryArtifact?, rightDump: LibraryArtifact?) throws -> CardComparison {
        guard leftDump?.cardID == nil || leftDump?.cardID == left.id,
              rightDump?.cardID == nil || rightDump?.cardID == right.id else {
            throw LibraryArtifactError.invalidSource
        }
        if let leftDump { _ = try artifactStore.verifiedData(for: leftDump) }
        if let rightDump { _ = try artifactStore.verifiedData(for: rightDump) }
        let leftCapture = try captureStore.load(for: left).first
        let rightCapture = try captureStore.load(for: right).first
        return CardComparisonService.compare(left, right, leftDump: leftDump, rightDump: rightDump,
                                             leftDetails: try? detailsStore.load(for: left.id),
                                             rightDetails: try? detailsStore.load(for: right.id),
                                             leftCapture: leftCapture, rightCapture: rightCapture)
    }

    func reload() {
        do {
            cards = try store.load()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
