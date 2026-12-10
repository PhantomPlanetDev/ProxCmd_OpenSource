import Foundation

enum MobileCommandBrowser {
    static func results(query: String, metadata: IcemanCommandMetadata?) -> [IcemanCommandEntry] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        return Array((metadata?.entries.values.filter {
            $0.command.localizedCaseInsensitiveContains(text) ||
            $0.description.localizedCaseInsensitiveContains(text) ||
            ($0.humanHelp?.localizedCaseInsensitiveContains(text) == true)
        }.sorted { $0.command < $1.command } ?? []).prefix(60))
    }
}
