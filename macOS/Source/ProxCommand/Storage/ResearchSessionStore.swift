import Foundation

enum ResearchSessionError: LocalizedError {
    case missingName
    case missingSession

    var errorDescription: String? {
        switch self {
        case .missingName: "Enter a session name."
        case .missingSession: "The session is unavailable."
        }
    }
}

struct ResearchSessionStore {
    let rootURL: URL

    init(rootURL: URL? = nil) {
        self.rootURL = rootURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "ProxCmdCommunity/Sessions")
    }

    func load() throws -> [ResearchSession] {
        guard FileManager.default.fileExists(atPath: rootURL.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: [.isDirectoryKey])
            .filter { try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true &&
                FileManager.default.fileExists(atPath: $0.appending(path: "session.json").path) }
            .map { try JSONDecoder().decode(ResearchSession.self, from: Data(contentsOf: $0.appending(path: "session.json"))) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    func create(name: String, at date: Date = Date()) throws -> ResearchSession {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw ResearchSessionError.missingName }
        let session = ResearchSession(id: UUID(), name: clean, notes: "", createdAt: date,
                                      updatedAt: date, references: [])
        try save(session)
        return session
    }

    func save(_ session: ResearchSession) throws {
        let directory = rootURL.appending(path: session.id.uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(session).write(to: directory.appending(path: "session.json"), options: .atomic)
    }

    func export(_ session: ResearchSession, to destination: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(session).write(to: destination, options: .atomic)
    }

    func delete(id: UUID) throws {
        let directory = rootURL.resolvingSymlinksInPath().appending(path: id.uuidString)
        let file = directory.appending(path: "session.json")
        guard directory.resolvingSymlinksInPath() == directory.standardizedFileURL,
              file.resolvingSymlinksInPath() == file.standardizedFileURL,
              let data = try? Data(contentsOf: file),
              let saved = try? JSONDecoder().decode(ResearchSession.self, from: data),
              saved.id == id else { throw ResearchSessionError.missingSession }
        try FileManager.default.removeItem(at: file)
        if (try? FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty) == true {
            try? FileManager.default.removeItem(at: directory)
        }
    }
}
