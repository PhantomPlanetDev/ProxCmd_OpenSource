import Foundation

struct IcemanCommandEntry: Codable, Equatable {
    let command: String
    let description: String
    var usage: String? = nil
    var isGroup: Bool? = nil
    var humanHelp: String? = nil
    var rawHelp: String? = nil
    var originalDescription: String? = nil
}

private struct IcemanCommandDocument: Decodable {
    let commands: [String: IcemanCommandEntry]
}

struct IcemanCommandMetadata {
    var entries: [String: IcemanCommandEntry]

    init(data: Data) throws {
        let document = try JSONDecoder().decode(IcemanCommandDocument.self, from: data)
        entries = document.commands.filter { key, entry in
            key == entry.command && (try? TerminalCommandPolicy.validate(key, readOnly: false)) != nil
        }
    }

    private static let packaged: [ConnectionClientRoute: IcemanCommandMetadata] =
        Dictionary(uniqueKeysWithValues: ConnectionClientRoute.allCases.compactMap { route in
            loadBundle().map { (route, $0) }
        })

    static func bundled(for route: ConnectionClientRoute = .proxmark5) -> IcemanCommandMetadata? {
        packaged[route]
    }

    private static func loadBundle() -> IcemanCommandMetadata? {
        guard let resource = Bundle.main.resourceURL?.appending(path: "ProxmarkClient.bundle/Contents/Resources/commands.json"),
              let data = try? Data(contentsOf: resource) else { return nil }
        guard var metadata = try? IcemanCommandMetadata(data: data) else { return nil }
        for review in ReviewedTerminalCatalog.bundled?.commands ?? [] {
            metadata.entries[review.command] = IcemanCommandEntry(
                command: review.command, description: review.humanDescription,
                usage: review.usage, isGroup: review.isGroup, humanHelp: review.humanHelp,
                rawHelp: review.rawHelp, originalDescription: review.originalDescription)
        }
        return metadata
    }

    func entry(for input: String) -> IcemanCommandEntry? {
        guard (try? TerminalCommandPolicy.validate(input, readOnly: false)) != nil else { return nil }
        let clean = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let exact = entries[clean] { return exact }
        if let help = entries[clean + " help"] { return help }
        let tokens = input.split(whereSeparator: \.isWhitespace).map { $0.lowercased() }
        return entries.values.filter { entry in
            let path = entry.command.split(separator: " ").map { $0.lowercased() }
            return entry.isGroup != true && tokens.starts(with: path)
        }.max { left, right in
            left.command.split(separator: " ").count < right.command.split(separator: " ").count
        }
    }

    func suggestions(matching query: String) -> [IcemanCommandEntry] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return entries.values.filter {
            text.isEmpty || $0.command.localizedCaseInsensitiveContains(text) ||
            $0.description.localizedCaseInsensitiveContains(text)
        }.sorted { $0.command < $1.command }
    }
}
