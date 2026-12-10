import Foundation

enum TerminalCommandError: LocalizedError, Equatable {
    case empty
    case unsafe

    var errorDescription: String? {
        switch self {
        case .empty: "Enter a command."
        case .unsafe: "Read-Only blocks this operation. Security commands, writes, and unreviewed commands require Read-Only Off."
        }
    }
}

enum TerminalCommandSafety: String, Codable, Equatable {
    case readOnly
    case activeSecurity
    case mutation
    case unknown
}

enum TerminalCommandPolicy {
    static func classify(_ input: String, reviewedCommands: Set<String>? = nil) -> TerminalCommandSafety {
        guard let tokens = tokenize(input), !tokens.isEmpty else { return .unknown }
        let normalized = tokens.map { $0.lowercased() }.joined(separator: " ")
        guard let entry = entry(for: tokens), reviewedCommands?.contains(entry.command) != false else { return .unknown }
        if entry.helpOnlyForms.contains(normalized) { return .readOnly }
        let arguments = Array(tokens.dropFirst(entry.command.split(separator: " ").count))
        if arguments.isEmpty && entry.bareValidationOnly { return .readOnly }
        for rule in entry.argumentRules {
            if rule.kind == "exactArguments" && arguments == rule.tokens { return rule.policy }
            if rule.kind == "anyOption" && arguments.contains(where: { token in
                rule.tokens.contains(String(token.split(separator: "=", maxSplits: 1)[0]))
            }) { return rule.policy }
        }
        if arguments.contains("--emu") { return .mutation }
        if arguments.contains("-e") && ["hf mf nested", "hf mf staticnested", "hf mf brute", "hf mf chk", "hf mf fchk"].contains(entry.command) {
            return .mutation
        }
        if entry.basePolicy == .readOnly && !entry.accepts(arguments) { return .unknown }
        return entry.basePolicy
    }

    static func validate(_ input: String, readOnly: Bool = true, reviewedCommands: Set<String>? = nil) throws -> String {
        let command = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { throw TerminalCommandError.empty }
        guard tokenize(command) != nil else { throw TerminalCommandError.unsafe }
        let help = tokenize(command).map { tokens in
            guard let entry = entry(for: tokens), reviewedCommands?.contains(entry.command) != false else { return false }
            return entry.helpOnlyForms.contains(tokens.map { $0.lowercased() }.joined(separator: " "))
        } ?? false
        guard help || !BWMTransportPolicy.protectedInput(command) else { throw TerminalCommandError.unsafe }
        if readOnly && classify(command, reviewedCommands: reviewedCommands) != .readOnly { throw TerminalCommandError.unsafe }
        return command
    }

    private static func entry(for tokens: [String]) -> ReviewedTerminalEntry? {
        for count in stride(from: tokens.count, through: 1, by: -1) {
            let path = tokens.prefix(count).map { $0.lowercased() }.joined(separator: " ")
            if let entry = ReviewedTerminalCatalog.entries[path] { return entry }
        }
        return nil
    }

    static func tokenize(_ input: String) -> [String]? {
        guard hasSafeSingleLineSyntax(input), !input.contains(where: { ";|&`$\\".contains($0) }) else { return nil }
        var result: [String] = []
        var token = ""
        var quote: Character?
        for character in input {
            if let delimiter = quote {
                if character == delimiter { quote = nil } else { token.append(character) }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character.isWhitespace {
                if !token.isEmpty { result.append(token); token = "" }
            } else { token.append(character) }
        }
        guard quote == nil else { return nil }
        if !token.isEmpty { result.append(token) }
        return result
    }

    private static func hasSafeSingleLineSyntax(_ command: String) -> Bool {
        !command.isEmpty && command.unicodeScalars.allSatisfy { scalar in
            scalar == "\t" || (!CharacterSet.controlCharacters.contains(scalar) && !CharacterSet.newlines.contains(scalar))
        }
    }
}
