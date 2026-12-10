import Foundation

nonisolated struct PM5DevelopmentCandidate: Equatable, Sendable {
    let source: FirmwareSourceIdentity
    let description: String
    let bwmHostBuild: Bool
    let parsedDescription: RRGGitDescription

    init(source: FirmwareSourceIdentity, description: String, bwmHostBuild: Bool = false) throws {
        guard let parsed = RRGGitDescription.parse(description), (parsed.distance ?? 0) > 0,
              parsed.dirty == false, let abbreviated = parsed.abbreviatedCommit,
              source.revision.count == 40, source.revision.lowercased().hasPrefix(abbreviated),
              source.tag == parsed.release.description,
              source.platform == "PM5" else { throw FirmwarePreparationError.unsupportedSource }
        self.bwmHostBuild = bwmHostBuild
        self.source = source
        self.description = description
        self.parsedDescription = parsed
        try validate()
    }
    func matchesReportedBuild(_ version: String) -> Bool {
        guard let reported = RRGGitDescription.parse(version), !reported.dirty,
              reported.release == parsedDescription.release,
              reported.distance == parsedDescription.distance,
              let revision = reported.abbreviatedCommit, revision.count >= 7 else { return false }
        return fullCommit.lowercased().hasPrefix(revision.lowercased())
    }

    var fullCommit: String { source.revision }
    var nearestReleaseTag: String { source.tag }

    var set: FirmwareCompatibilitySet {
        let version = parsedDescription.release
        let release = SupportedFirmwareRelease(version: version, nickname: "RRG Development",
                                               releaseDate: "", upstreamRevision: String(source.revision.prefix(9)),
                                               targetHardware: .proxmark5)
        var result = FirmwareCompatibilitySet(identifier: "pm5-development-" + source.revision + (bwmHostBuild ? "-bwm" : ""),
                                              release: release, requiredClientVersion: version,
                                              requiredDeviceFirmwareVersion: version, package: nil)
        result.developmentDescription = description
        result.bwmHostBuild = bwmHostBuild
        return result
    }

    func validate() throws {
        guard (parsedDescription.distance ?? 0) > 0, parsedDescription.dirty == false,
              let abbreviated = parsedDescription.abbreviatedCommit,
              source.revision.count == 40,
              source.revision.lowercased().hasPrefix(abbreviated),
              source.tag == parsedDescription.release.description,
              source.platform == "PM5" else { throw FirmwarePreparationError.unsupportedSource }
        try source.validate(against: set, approvedSources: [source])
    }
}

nonisolated struct PM5DevelopmentDiscovery {
    let cacheRoot: URL
    let discoverSource: @Sendable (URL) throws -> PM5DevelopmentCandidate

    init(cacheRoot: URL, discoverSource: @escaping @Sendable (URL) throws -> PM5DevelopmentCandidate = Self.discover) {
        self.cacheRoot = cacheRoot
        self.discoverSource = discoverSource
    }

    nonisolated static var applicationSupport: Self {
        Self(cacheRoot: CachedRRGSourceAcquirer.applicationSupport.root)
    }

    func refresh() async throws -> PM5DevelopmentCandidate {
        let cacheRoot = cacheRoot
        let discoverSource = discoverSource
        let task = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try discoverSource(cacheRoot)
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private static func discover(cacheRoot: URL) throws -> PM5DevelopmentCandidate {
        try Task.checkCancellation()
        let manager = FileManager.default
        try manager.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
        let staging = cacheRoot.appending(path: ".development-" + UUID().uuidString)
        defer { try? manager.removeItem(at: staging) }
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        let checkout = staging.appending(path: "source")
        try FirmwareBuildProcess.run("/usr/bin/git", ["clone", "--filter=blob:none", "--no-checkout",
                                                    "--branch", "master", FirmwareSourceIdentity.supported.repository,
                                                    checkout.path], in: staging)
        try Task.checkCancellation()
        let revision = try FirmwareBuildProcess.output("/usr/bin/git", ["rev-parse", "HEAD"], in: checkout)
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard revision.count == 40, revision.allSatisfy(\.isHexDigit) else {
            throw FirmwarePreparationError.sourceRevisionMismatch
        }
        try FirmwareBuildProcess.run("/usr/bin/git", ["checkout", "--detach", revision], in: checkout)
        try Task.checkCancellation()
        let description = try FirmwareBuildProcess.output("/usr/bin/git", ["describe", "--tags", "--long",
                                                                   "--match", "v[0-9]*"], in: checkout)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = RRGGitDescription.parse(description), (parsed.distance ?? 0) > 0,
              let abbreviated = parsed.abbreviatedCommit,
              revision.hasPrefix(abbreviated) else { throw FirmwarePreparationError.unsupportedSource }
        try PM5SourceEvidence.verify(in: checkout)
        try Task.checkCancellation()
        let source = FirmwareSourceIdentity(repository: FirmwareSourceIdentity.supported.repository,
                                            tag: parsed.release.description, revision: revision, platform: "PM5")
        let candidate = try PM5DevelopmentCandidate(source: source, description: description)
        let destination = cacheRoot.appending(path: source.tag).appending(path: revision)
        if manager.fileExists(atPath: destination.path) {
            try verifyCache(at: destination, source: source)
        } else {
            try Task.checkCancellation()
            try JSONEncoder().encode(source).write(to: checkout.appending(path: "source-identity.json"), options: .atomic)
            try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.moveItem(at: checkout, to: destination)
        }
        return candidate
    }

    static func verifyCache(at directory: URL, source: FirmwareSourceIdentity) throws {
        let file = directory.appending(path: "source-identity.json")
        guard let recorded = try? JSONDecoder().decode(FirmwareSourceIdentity.self, from: Data(contentsOf: file)),
              recorded == source,
              try FirmwareBuildProcess.output("/usr/bin/git", ["rev-parse", "HEAD"], in: directory)
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == source.revision,
              try FirmwareBuildProcess.output("/usr/bin/git", ["status", "--porcelain", "--untracked-files=no"], in: directory)
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              try FirmwareBuildProcess.output("/usr/bin/git", ["remote", "get-url", "origin"], in: directory)
                .trimmingCharacters(in: .whitespacesAndNewlines) == source.repository else {
            throw FirmwarePreparationError.sourceRevisionMismatch
        }
        try PM5SourceEvidence.verify(in: directory)
    }
}
