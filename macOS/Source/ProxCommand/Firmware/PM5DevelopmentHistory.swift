import Foundation

struct PM5DevelopmentTestRecord: Codable, Equatable, Identifiable {
    let id: UUID
    let timestamp: Date
    let targetDescription: String
    let exactSourceCommit: String
    let clientSourceCommit: String
    let fullimageSourceCommit: String
    var preparationResult: String
    var flashResult: String
    var reportedFirmwareBuild: String?
    var pairing: String?
    var protocolState: String?
}

struct PM5DevelopmentHistoryStore {
    let root: URL
    let enabled: Bool

    static var designTest: Self {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return Self(root: base.appending(path: "ProxCmdCommunity/Logs/PM5 Development"),
                    enabled: Bundle.main.bundleURL.lastPathComponent == "ProxCmd_DesignTest.app")
    }

    func save(_ record: PM5DevelopmentTestRecord) throws {
        guard enabled else { return }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(record).write(to: root.appending(path: record.id.uuidString + ".json"), options: .atomic)
    }
}
