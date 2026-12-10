import Foundation

struct PhysicalCardIdentity: Codable, Hashable {
    let technology: String
    let frequency: ScanFrequency
    let identifier: String

    private var normalizedTechnology: String {
        technology.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var normalizedIdentifier: String {
        identifier.split(whereSeparator: { $0.isWhitespace }).joined().uppercased()
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.normalizedTechnology == rhs.normalizedTechnology &&
        lhs.frequency == rhs.frequency &&
        lhs.normalizedIdentifier == rhs.normalizedIdentifier
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(normalizedTechnology)
        hasher.combine(frequency)
        hasher.combine(normalizedIdentifier)
    }
}

struct SavedCard: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var formFactor: String? = nil
    var isFavorite: Bool = false
    let identity: PhysicalCardIdentity
    var readInformation: IClassCardInfo?
    var basicReadInformation: BasicCardInfo? = nil
    var hidReadInformation: HIDProxCardInfo? = nil
    var scanRawOutput: String
    var readRawOutput: String
    let createdAt: Date
    var lastSeenAt: Date
    var provenance: [DeviceProvenanceEvent]? = nil

    var provenanceEvents: [DeviceProvenanceEvent] { provenance ?? [] }
    var provenanceBadges: [PhysicalDeviceFamily] { DeviceProvenance.badges(for: provenanceEvents) }
}
