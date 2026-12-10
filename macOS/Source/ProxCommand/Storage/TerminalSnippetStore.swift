import Foundation
import Observation

enum TerminalSnippetError: LocalizedError {
    case missingNameOrCommand
    case missingCommand
    case catalogUnavailable
    case unrecognizedCommand

    var errorDescription: String? {
        switch self {
        case .missingNameOrCommand: "Enter a name."
        case .missingCommand: "Enter a command."
        case .catalogUnavailable: "Command checking is unavailable for this Reader."
        case .unrecognizedCommand: "This command is not in the Reader's supported command list. Check its spelling and try again."
        }
    }
}

struct TerminalSnippet: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var command: String
}

@MainActor
@Observable
final class TerminalSnippetStore {
    private(set) var snippets: [TerminalSnippet] = []
    private let fileURL: URL

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "ProxCmdCommunity/Logs/terminal-snippets.json")
        if let data = try? Data(contentsOf: self.fileURL),
           let stored = try? JSONDecoder().decode([TerminalSnippet].self, from: data) {
            snippets = stored
        }
    }

    func add(command: String, metadata: IcemanCommandMetadata?) throws {
        let cleanCommand = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !BWMTransportPolicy.protectedInput(cleanCommand) else { throw TerminalCommandError.unsafe }
        guard !cleanCommand.isEmpty else { throw TerminalSnippetError.missingCommand }
        guard let metadata else { throw TerminalSnippetError.catalogUnavailable }
        guard metadata.entry(for: cleanCommand) != nil else { throw TerminalSnippetError.unrecognizedCommand }
        guard !snippets.contains(where: { $0.command == cleanCommand }) else { return }
        let updated = snippets + [TerminalSnippet(id: UUID(), name: cleanCommand, command: cleanCommand)]
        try persist(updated)
        snippets = updated
    }

    func remove(_ id: UUID) throws {
        let updated = snippets.filter { $0.id != id }
        try persist(updated)
        snippets = updated
    }

    func rename(_ id: UUID, to name: String) throws {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { throw TerminalSnippetError.missingNameOrCommand }
        guard let index = snippets.firstIndex(where: { $0.id == id }) else { return }
        var updated = snippets
        updated[index].name = cleanName
        try persist(updated)
        snippets = updated
    }

    private func persist(_ updated: [TerminalSnippet]) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(updated).write(to: fileURL, options: .atomic)
    }
}
