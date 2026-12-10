import Foundation

enum PhysicalDeviceFamily: String, Codable, CaseIterable, Hashable {
    case proxmark5
    case proxmark3
    case proxmark3Easy
    case iCopyX
    case icsDecoder
    case unknown

    var badge: String? {
        switch self {
        case .proxmark5: "PM5"
        case .proxmark3: "PM3"
        case .proxmark3Easy: "PM3"
        case .iCopyX: "iCopy-X"
        case .icsDecoder: "ICS Decoder"
        case .unknown: nil
        }
    }

    var displayName: String {
        switch self {
        case .proxmark5: "Proxmark5"
        case .proxmark3: "Proxmark3"
        case .proxmark3Easy: "Proxmark3"
        case .iCopyX: "iCopy-X"
        case .icsDecoder: "ICS Decoder"
        case .unknown: "Unknown device"
        }
    }

    var normalOperationFamily: PhysicalDeviceFamily {
        self == .proxmark3Easy ? .proxmark3 : self
    }
}

enum DeviceProvenanceRole: String, Codable {
    case scan
    case read
    case decoded
    case recovered
    case written
    case verified
    case imported

    var displayName: String { rawValue.capitalized }
}

struct DeviceProvenanceEvent: Codable, Equatable, Identifiable {
    let id: UUID
    let family: PhysicalDeviceFamily
    let role: DeviceProvenanceRole
    let timestamp: Date
    let hardwareProfile: String?
    let clientVersion: String?
    let sourceRecordID: UUID?

    init(family: PhysicalDeviceFamily, role: DeviceProvenanceRole, timestamp: Date = .now,
         hardwareProfile: String? = nil, clientVersion: String? = nil, sourceRecordID: UUID? = nil,
         id: UUID = UUID()) {
        self.id = id
        self.family = family
        self.role = role
        self.timestamp = timestamp
        self.hardwareProfile = hardwareProfile
        self.clientVersion = clientVersion
        self.sourceRecordID = sourceRecordID
    }
}

enum DeviceProvenance {
    static func family(for profile: DeviceProfile?) -> PhysicalDeviceFamily {
        guard let operationProfile = DeviceOperationProfiles.profile(for: profile),
              operationProfile.permits(.read) else { return .unknown }
        return operationProfile.family
    }

    static func readEvent(for profile: DeviceProfile?, at date: Date) -> DeviceProvenanceEvent? {
        let family = family(for: profile)
        guard family != .unknown else { return nil }
        return DeviceProvenanceEvent(family: family, role: .read, timestamp: date,
                                     hardwareProfile: profile?.hardware.model,
                                     clientVersion: profile?.firmware.clientVersion)
    }

    static func scanEvent(for profile: DeviceProfile?, at date: Date) -> DeviceProvenanceEvent? {
        guard let operationProfile = DeviceOperationProfiles.profile(for: profile),
              operationProfile.permits(.saveObservation) else { return nil }
        return DeviceProvenanceEvent(family: operationProfile.family, role: .scan, timestamp: date,
                                     hardwareProfile: profile?.hardware.model,
                                     clientVersion: profile?.firmware.clientVersion)
    }

    static func badges(for events: [DeviceProvenanceEvent]) -> [PhysicalDeviceFamily] {
        var seen = Set<PhysicalDeviceFamily>()
        return events.map { $0.family.normalOperationFamily }
            .filter { $0 != .unknown && seen.insert($0).inserted }
    }

    static func derivedTargetEvents(from source: SavedCard, writer: PhysicalDeviceFamily,
                                    timestamp: Date, hardwareProfile: String? = nil,
                                    clientVersion: String? = nil) -> [DeviceProvenanceEvent] {
        let inherited = source.provenanceEvents
            .filter { $0.role == .decoded || $0.role == .recovered || $0.role == .imported }
            .map { event in
                DeviceProvenanceEvent(family: event.family, role: event.role, timestamp: event.timestamp,
                                      hardwareProfile: event.hardwareProfile,
                                      clientVersion: event.clientVersion, sourceRecordID: source.id)
            }
        return inherited + [
            DeviceProvenanceEvent(family: writer, role: .written, timestamp: timestamp,
                                  hardwareProfile: hardwareProfile, clientVersion: clientVersion,
                                  sourceRecordID: source.id),
            DeviceProvenanceEvent(family: writer, role: .verified, timestamp: timestamp,
                                  hardwareProfile: hardwareProfile, clientVersion: clientVersion,
                                  sourceRecordID: source.id)
        ]
    }
}
