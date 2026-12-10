import CryptoKit
import Foundation

nonisolated struct TerminalSourceReview: Decodable, Sendable {
    struct Route: Decodable, Sendable {
        let file: String
        let table: String
        let name: String
        let handler: String
    }
    struct Command: Decodable, Sendable {
        let file: String
        let functions: [String: String]
        let routes: [Route]
    }
    let sourceRevision: String
    let commonFiles: [String: String]
    let dispatcher: String
    let commands: [String: Command]

    static func tokens(_ text: String) -> [String] {
        let pattern = #""(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|/\*[\s\S]*?\*/|//[^\n]*|[A-Za-z_][A-Za-z_0-9]*|[0-9]+|[^\s]"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            guard let range = Range($0.range, in: text) else { return nil }
            let token = String(text[range])
            return token.hasPrefix("//") || token.hasPrefix("/*") ? nil : token
        }
    }

    static func body(_ tokens: [String], name: String, opening: String = "(", closing: String = ")") -> [String]? {
        guard tokens.count > 3 else { return nil }
        for start in 0..<(tokens.count - 2) where tokens[start] == name && tokens[start + 1] == opening {
            var depth = 0
            var end = start + 1
            while end < tokens.count {
                if tokens[end] == opening { depth += 1 }
                if tokens[end] == closing { depth -= 1 }
                if depth == 0 { break }
                end += 1
            }
            end += 1
            if opening == "[", end < tokens.count, tokens[end] == "=" { end += 1 }
            guard end < tokens.count, tokens[end] == "{" else { continue }
            let begin = end
            depth = 0
            while end < tokens.count {
                if tokens[end] == "{" { depth += 1 }
                if tokens[end] == "}" { depth -= 1 }
                if depth == 0 { return Array(tokens[begin...end]) }
                end += 1
            }
        }
        return nil
    }

    static func hash(_ tokens: [String]) -> String {
        SHA256.hash(data: Data(tokens.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func matchingCommands(read: (String) throws -> String) throws -> Set<String> {
        var files: [String: [String]] = [:]
        var functions: [String: String] = [:]
        func file(_ path: String) throws -> [String] {
            if let value = files[path] { return value }
            let value = Self.tokens(try read(path))
            files[path] = value
            return value
        }
        for (path, expected) in commonFiles {
            guard Self.hash(try file(path)) == expected else { return [] }
        }
        guard let dispatch = Self.body(try file("client/src/cmdparser.c"), name: "CmdsParse"),
              Self.hash(dispatch) == dispatcher else { return [] }
        var matched = Set<String>()
        for (name, command) in commands {
            let source = try file(command.file)
            let unchanged = command.functions.allSatisfy { function, expected in
                let key = command.file + ":" + function
                if functions[key] == nil {
                    functions[key] = Self.body(source, name: function).map(Self.hash) ?? ""
                }
                return functions[key] == expected
            }
            guard unchanged else { continue }
            var routesMatch = true
            for route in command.routes {
                guard let table = Self.body(try file(route.file), name: route.table, opening: "[", closing: "]") else {
                    routesMatch = false; break
                }
                let row = ["{", "\"" + route.name + "\"", ",", route.handler, ","]
                guard table.count >= row.count,
                      (0...(table.count - row.count)).contains(where: { Array(table[$0..<($0 + row.count)]) == row }) else {
                    routesMatch = false; break
                }
            }
            if routesMatch { matched.insert(name) }
        }
        return matched
    }

    @MainActor static func verifiedCommands(for executable: URL) async -> Set<String> {
        if ReviewedTerminalCatalog.matchesExecutable(executable) { return Set(ReviewedTerminalCatalog.entries.keys) }
        guard let proofURL = Bundle.main.url(forResource: "TerminalSourceReview", withExtension: "json"),
              let data = try? Data(contentsOf: proofURL),
              let proof = try? JSONDecoder().decode(Self.self, from: data),
              proof.sourceRevision == ReviewedTerminalCatalog.bundled?.identity.source_revision else { return [] }
        let directory = executable.deletingLastPathComponent()
        let source: FirmwareSourceIdentity
        if let data = try? Data(contentsOf: directory.appending(path: "client-manifest.json")),
           let manifest = try? JSONDecoder().decode(PreparedFirmwareClientManifest.self, from: data),
           manifest.trackedSourceClean == true,
           PackagedClientIdentity.hash(of: executable) == manifest.executableHash {
            source = manifest.source
        } else if let data = try? Data(contentsOf: directory.deletingLastPathComponent().appending(path: "manifest.json")),
                  let manifest = try? JSONDecoder().decode(LocalFirmwareManifest.self, from: data),
                  manifest.trackedSourceClean == true,
                  let client = manifest.components.first(where: { $0.component == .client }),
                  directory.deletingLastPathComponent().appending(path: client.relativePath).standardizedFileURL == executable.standardizedFileURL,
                  PackagedClientIdentity.hash(of: executable) == client.sha256 {
            source = manifest.source
        } else { return [] }
        guard source.repository == FirmwareSourceIdentity.supported.repository, source.platform == "PM5",
              source.revision.count == 40, source.revision.allSatisfy(\.isHexDigit),
              source.tag == "v4.23346" else { return [] }
        let root = CachedRRGSourceAcquirer.applicationSupport.root.appending(path: source.tag).appending(path: source.revision)
        return await Task.detached(priority: .utility) {
            do {
                let revision = try FirmwareBuildProcess.output("/usr/bin/git", ["rev-parse", "HEAD"], in: root)
                let changed = try FirmwareBuildProcess.output("/usr/bin/git", ["status", "--porcelain", "--untracked-files=no"], in: root)
                guard revision.trimmingCharacters(in: .whitespacesAndNewlines) == source.revision,
                      changed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return Set<String>() }
                return try proof.matchingCommands { try String(contentsOf: root.appending(path: $0), encoding: .utf8) }
            } catch { return Set<String>() }
        }.value
    }
}
