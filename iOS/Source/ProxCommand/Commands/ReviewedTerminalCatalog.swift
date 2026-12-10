import Foundation

struct TerminalArgumentRule: Codable, Equatable {
    let kind: String
    let tokens: [String]
    let policy: TerminalCommandSafety
}

struct ReviewedTerminalEntry: Codable {
    let command: String
    let humanDescription: String
    let humanHelp: String?
    let basePolicy: TerminalCommandSafety
    let helpOnlyForms: [String]
    let bareValidationOnly: Bool
    let argumentRules: [TerminalArgumentRule]
    let options: [String: Bool]
    let allowsPositionals: Bool
    let remainingUnknownReason: String?
    let sourceEvidence: [String]
    let reviewedAgainstClientRevision: String
    let originalDescription: String?
    let rawHelp: String
    let rawHelpSHA256: String
    let usage: String?
    let isGroup: Bool

    func accepts(_ arguments: [String]) -> Bool {
        var index = 0
        while index < arguments.count {
            let token = arguments[index]
            if token.hasPrefix("-") {
                let parts = token.split(separator: "=", maxSplits: 1).map(String.init)
                guard let takesValue = options[parts[0]] else { return false }
                if parts.count == 2 {
                    guard takesValue else { return false }
                } else if takesValue {
                    index += 1
                    guard index < arguments.count else { return false }
                }
            } else if !allowsPositionals {
                return false
            }
            index += 1
        }
        return true
    }
}

struct ReviewedTerminalCatalog: Decodable {
    struct Identity: Decodable {
        let source_revision: String
        let client_sha256: String
        let capabilities_version: Int
    }

    let identity: Identity
    let commands: [ReviewedTerminalEntry]

    static let bundled: ReviewedTerminalCatalog? = {
#if os(iOS)
        return MobileClientContract.catalog
#else
        guard let url = Bundle.main.url(forResource: "TerminalCommandCatalog", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let catalog = try? JSONDecoder().decode(Self.self, from: data),
              let client = PackagedClientIdentity.bundled,
              catalog.identity.source_revision == client.sourceRevision,
              catalog.identity.client_sha256 == client.executableSHA256,
              catalog.identity.capabilities_version == client.capabilitiesVersion,
              Set(catalog.commands.map(\.command)).count == catalog.commands.count,
              catalog.commands.allSatisfy({ $0.reviewedAgainstClientRevision == client.sourceRevision }) else { return nil }
        return catalog
#endif
    }()

    static let entries: [String: ReviewedTerminalEntry] =
        Dictionary(uniqueKeysWithValues: bundled?.commands.map { ($0.command, $0) } ?? [])

    static let helpForms = Set(bundled?.commands.flatMap(\.helpOnlyForms) ?? [])

    static func matchesExecutable(_ url: URL) -> Bool {
        guard let expected = bundled?.identity.client_sha256 else { return false }
        return PackagedClientIdentity.hash(of: url) == expected
    }
}
