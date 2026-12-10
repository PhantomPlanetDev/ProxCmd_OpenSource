import Foundation

enum MobileActivityEvent: String, Codable {
    case scan, read, save, connected
}

struct MobileActivity: Identifiable, Codable {
    let id: UUID
    let event: String
    let reader: String
    let date: Date
}

struct MobileActivityDocument: Codable {
    var counts: [String: Int] = [:]
    var entries: [MobileActivity] = []
}

extension MobileData {
    func recordComparison(_ first: SavedCard, _ second: SavedCard, profile: DeviceProfile?) {
        guard first.id != second.id,
              CardComparisonService.compare(first, second).hasComparableInformation else { return }
    }
    func recordActivity(_ event: MobileActivityEvent, profile: DeviceProfile, subject: String, technology: String?, frequency: ScanFrequency?) {
        guard profile.hardware.uniqueIdentifier != nil else { return }
        activity.counts[event.rawValue, default: 0] += 1
        activity.entries.insert(MobileActivity(id: UUID(), event: event.rawValue, reader: profile.hardware.displayName, date: .now), at: 0)
        activity.entries = Array(activity.entries.prefix(200))
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try JSONEncoder().encode(activity).write(to: root.appending(path: "activity.json"), options: .atomic)
        } catch { self.error = error.localizedDescription }
    }
    func link(_ card: SavedCard, to sessionID: UUID) throws {
        guard var session = sessions.first(where: { $0.id == sessionID }) else { throw ResearchSessionError.missingSession }
        if !session.references.contains(where: { $0.kind == .card && $0.resourceID == card.id.uuidString }) {
            session.references.append(ResearchReference(id: UUID(), kind: .card, resourceID: card.id.uuidString, label: card.name, linkedAt: .now))
            session.updatedAt = .now
            try sessionStore.save(session)
            reload()
        }
    }
    func image(for card: SavedCard) -> IClassImage? {
        let files = (try? artifactStore.artifacts(for: card.id)) ?? []
        for artifact in files where artifact.kind == .dump {
            if let bytes = try? artifactStore.verifiedData(for: artifact),
               let image = try? IClassImage.importData(bytes, expectedCSN: card.identity.identifier) { return image }
        }
        return nil
    }
}
