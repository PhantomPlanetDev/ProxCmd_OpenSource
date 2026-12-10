import Foundation
import Observation

@MainActor
@Observable
final class TerminalHistory {
    private(set) var commands: [String] = []
    private var position: Int?
    private var draft = ""
    private let fileURL: URL
    private var persistenceEnabled = false

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "ProxCmdCommunity/Logs/terminal-history.json")
    }

    func setPersistence(_ enabled: Bool) {
        guard persistenceEnabled != enabled else { return }
        persistenceEnabled = enabled
        if enabled {
            let stored = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
            commands = Array((stored + commands).suffix(500))
            persist()
        }
    }

    func record(_ command: String) {
        commands.append(command)
        commands = Array(commands.suffix(500))
        position = nil
        draft = ""
        persist()
    }

    func search(_ query: String) -> [String] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return commands.reversed().filter { text.isEmpty || $0.localizedCaseInsensitiveContains(text) }
    }

    func clear() {
        commands = []
        position = nil
        draft = ""
        try? FileManager.default.removeItem(at: fileURL)
    }

    func previous(current: String) -> String {
        guard !commands.isEmpty else { return current }
        if position == nil { draft = current }
        position = max(0, (position ?? commands.count) - 1)
        return commands[position!]
    }

    func next() -> String {
        guard let position else { return draft }
        let next = position + 1
        if next >= commands.count {
            self.position = nil
            return draft
        }
        self.position = next
        return commands[next]
    }

    private func persist() {
        guard persistenceEnabled else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(commands).write(to: fileURL, options: .atomic)
        } catch { }
    }
}
