import Foundation

nonisolated struct IcemanReleaseVersion: Hashable, Comparable, CustomStringConvertible, Sendable {
    let major: Int
    let release: Int

    var description: String { "v\(major).\(release)" }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.release) < (rhs.major, rhs.release)
    }

    nonisolated static func normalize(_ value: String) -> Self? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let version: String
        if trimmed.hasPrefix("Iceman/") {
            let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 3, !parts[1].isEmpty else { return nil }
            version = String(parts[2])
        } else {
            version = trimmed
        }
        let pattern = #"^v([0-9]+)\.([0-9]+)(?:-[0-9]+(?:-g[0-9A-Fa-f]+)?(?:-suspect)?|-suspect)?$"#
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: version, range: NSRange(version.startIndex..., in: version)),
              match.range == NSRange(version.startIndex..., in: version),
              let majorRange = Range(match.range(at: 1), in: version),
              let releaseRange = Range(match.range(at: 2), in: version),
              let major = Int(version[majorRange]),
              let release = Int(version[releaseRange]) else { return nil }
        return Self(major: major, release: release)
    }
}

nonisolated struct RRGGitDescription: Equatable, Sendable {
    let release: IcemanReleaseVersion
    let distance: Int?
    let abbreviatedCommit: String?
    let dirty: Bool

    nonisolated static func parse(_ raw: String?) -> Self? {
        guard let raw else { return nil }
        let token = raw.split(separator: "/").last.map(String.init) ?? raw
        let pattern = #"^v([0-9]+)\.([0-9]+)(?:-([0-9]+)-g([0-9a-fA-F]{7,40}))?(-dirty|-suspect|-unclean)?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: token, range: NSRange(token.startIndex..., in: token)),
              match.range == NSRange(token.startIndex..., in: token),
              let major = group(1, in: token, match).flatMap(Int.init),
              let release = group(2, in: token, match).flatMap(Int.init) else { return nil }
        return Self(release: IcemanReleaseVersion(major: major, release: release),
                    distance: group(3, in: token, match).flatMap(Int.init),
                    abbreviatedCommit: group(4, in: token, match)?.lowercased(),
                    dirty: group(5, in: token, match) != nil)
    }

    var compactRevision: String? {
        guard !dirty, let distance, distance > 0, let abbreviatedCommit else { return nil }
        return "Rev \(distance) · \(abbreviatedCommit)"
    }

    nonisolated private static func group(_ index: Int, in text: String, _ match: NSTextCheckingResult) -> String? {
        guard let range = Range(match.range(at: index), in: text) else { return nil }
        return String(text[range])
    }
}

nonisolated struct FirmwareIdentityPresentation: Equatable, Sendable {
    let raw: String
    var description: RRGGitDescription? { RRGGitDescription.parse(raw) }
    var revision: String? { description?.abbreviatedCommit.map { "g" + $0 } }
    var displayName: String {
        guard let parsed = description else { return raw.replacingOccurrences(of: "-suspect", with: "") }
        if parsed.distance != nil || parsed.dirty { return parsed.release.description + " (Development Build)" }
        return parsed.release.description == "v4.23346" ? "Frosty Lemon · " + parsed.release.description : parsed.release.description
    }
}

struct InstalledApplicationVersion: Equatable {
    let version: String
    let build: String?

    var displayValue: String {
        build.map { version + " (" + $0 + ")" } ?? version
    }

    static var current: Self {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        return Self(version: version, build: build)
    }
}

