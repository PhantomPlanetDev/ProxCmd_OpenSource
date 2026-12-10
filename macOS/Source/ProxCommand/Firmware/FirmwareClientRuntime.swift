import Foundation

struct PreparedFirmwareClientManifest: Codable {
    let source: FirmwareSourceIdentity
    let version: String
    let sourceChecksum: String
    let executableHash: String
    let resourcesHash: String
    let buildOutput: String
    var bwmHostBuild: Bool? = nil
    var trackedSourceClean: Bool? = nil
    var capabilitiesVersion: Int? = nil
}

struct PreparedFirmwareClient {
    let directory: URL
    let manifest: PreparedFirmwareClientManifest

    var executable: URL { directory.appending(path: "proxmark3") }
    var resources: URL { directory.appending(path: "resources") }

    func verifyStoredIdentity(set: FirmwareCompatibilitySet, approvedSources: [FirmwareSourceIdentity]) throws {
        try manifest.source.validate(against: set, approvedSources: approvedSources)
        guard (manifest.bwmHostBuild ?? false) == set.bwmHostBuild, manifest.version == set.requiredClientVersion.description,
              try LocalFirmwareManifest.sha256(of: executable) == manifest.executableHash,
              try LocalFirmwareManifest.sha256(of: resources) == manifest.resourcesHash,
              FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw failure("Prepared client files or build configuration failed integrity verification.", set: set, actual: manifest.buildOutput)
        }
        try verifyOutput(manifest.buildOutput, set: set)
    }

    func verify(set: FirmwareCompatibilitySet, approvedSources: [FirmwareSourceIdentity]) throws {
        try verifyStoredIdentity(set: set, approvedSources: approvedSources)
        let output: String
        do { output = try FirmwareBuildProcess.output(executable.path, ["--incognito", "--version"], in: directory) }
        catch { throw failure("Could not read the prepared client's version information.", set: set, actual: error.localizedDescription) }
        try verifyOutput(output, set: set)
    }

    private func verifyOutput(_ output: String, set: FirmwareCompatibilitySet) throws {
        guard LocalFirmwareClientVerifier.matches(output, set: set, sourceChecksum: manifest.sourceChecksum,
                                                 allowUndecided: manifest.trackedSourceClean == true) else {
            throw failure("Built client identity does not match the selected source.", set: set, actual: output)
        }
    }

    private func failure(_ reason: String, set: FirmwareCompatibilitySet, actual: String) -> FirmwarePreparationError {
        .buildDiagnostic(reason + "\n" + verificationDetails(set: set) + "\nActual output: " + actual)
    }

    func verificationDetails(set: FirmwareCompatibilitySet) -> String {
        "Expected version: " + (set.developmentDescription ?? set.requiredClientVersion.description) +
        "\nSource revision: " + manifest.source.revision + "\nExpected source checksum: " + manifest.sourceChecksum +
        "\nExecutable: " + executable.path + "\nSHA-256: " + manifest.executableHash +
        "\nCapabilities Version: " + (manifest.capabilitiesVersion.map(String.init) ?? "Not recorded in this retained manifest") +
        "\nVerified build output: " + manifest.buildOutput
    }
}

struct PreparedFirmwareClientStore {
    let root: URL
    let approvedSources: [FirmwareSourceIdentity]

    static var applicationSupport: Self {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return Self(root: base.appending(path: "ProxCmdCommunity/Device Runtimes/Proxmark5/Clients"),
                    approvedSources: FirmwareRestoreCatalog.production.approvedSources)
    }

    func retained(set: FirmwareCompatibilitySet) throws -> PreparedFirmwareClient? {
        let directory = root.appending(path: set.storageIdentifier)
        let file = directory.appending(path: "client-manifest.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let manifest = try JSONDecoder().decode(PreparedFirmwareClientManifest.self, from: Data(contentsOf: file))
        let client = PreparedFirmwareClient(directory: directory, manifest: manifest)
        try client.verify(set: set, approvedSources: approvedSources)
        return client
    }

    func install(staged directory: URL, manifest: PreparedFirmwareClientManifest,
                 set: FirmwareCompatibilitySet) throws -> PreparedFirmwareClient {
        let client = PreparedFirmwareClient(directory: directory, manifest: manifest)
        try client.verify(set: set, approvedSources: approvedSources)
        if let existing = try retained(set: set) { return existing }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(manifest).write(to: directory.appending(path: "client-manifest.json"), options: .atomic)
        let destination = root.appending(path: set.storageIdentifier)
        try FileManager.default.moveItem(at: directory, to: destination)
        return PreparedFirmwareClient(directory: destination, manifest: manifest)
    }
}

extension LocalPM5CompatibilityPreparer {
    func prepareClient(source: RetrievedFirmwareSource, set: FirmwareCompatibilitySet,
                       into directory: URL) async throws -> PreparedFirmwareClientManifest {
        try source.identity.validate(against: set, approvedSources: approvedSources)
        try PM5SourceEvidence.verify(in: source.directory)
        let environment = buildEnvironment
        try verifySourceRevision(source, environment: environment)
        let compiler = try await toolchain.acquire()
        let workspace = source.directory.deletingLastPathComponent()
        let buildCompiler = try ManagedARMToolchain.buildFacingCompiler(canonical: compiler, in: workspace)
        let cross = try ManagedARMToolchain.crossPrefix(for: buildCompiler)
        let lz4Library = try lz4.build(in: workspace)
        try FirmwareBuildProcess.run("/bin/sh", ["tools/mkversion.sh", "--force", "--undecided", source.directory.deletingLastPathComponent().appending(path: "version-evidence.c").path],
                                     in: source.directory, environment: environment)
        try FirmwareBuildProcess.run("/usr/bin/make", Self.clientBuildArguments(cross: cross, lz4Library: lz4Library, bwm: set.bwmHostBuild),
                                     in: source.directory, environment: environment)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source.directory.appending(path: "client/proxmark3"),
                                         to: directory.appending(path: "proxmark3"))
        try FileManager.default.copyItem(at: source.directory.appending(path: "client/resources"),
                                         to: directory.appending(path: "resources"))
        try verifySourceRevision(source, environment: environment)
        let checksum = try generatedSourceChecksum(in: source.directory)
        let output = try FirmwareBuildProcess.output(directory.appending(path: "proxmark3").path, ["--version"], in: directory)
        guard LocalFirmwareClientVerifier.matches(output, set: set, sourceChecksum: checksum, allowUndecided: true) else {
            throw FirmwarePreparationError.buildDiagnostic("Built client identity does not match the selected source.\nExpected: " +
                (set.developmentDescription ?? set.requiredClientVersion.description) + "\nSource revision: " + source.identity.revision +
                "\nExpected source checksum: " + checksum + "\nExecutable: " + directory.appending(path: "proxmark3").path +
                "\nActual output: " + output)
        }
        let linked = try FirmwareBuildProcess.output("/usr/bin/otool", ["-L", directory.appending(path: "proxmark3").path], in: directory)
        let dependencies = linked.components(separatedBy: .newlines).dropFirst()
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard dependencies.allSatisfy({ line in
            let path = line.trimmingCharacters(in: .whitespaces).components(separatedBy: .whitespaces).first ?? ""
            return path.hasPrefix("/usr/lib/") || path.hasPrefix("/System/Library/")
        }) else { throw FirmwarePreparationError.clientVerificationFailed }
        return PreparedFirmwareClientManifest(
            source: source.identity, version: set.requiredClientVersion.description,
            sourceChecksum: checksum,
            executableHash: try LocalFirmwareManifest.sha256(of: directory.appending(path: "proxmark3")),
            resourcesHash: try LocalFirmwareManifest.sha256(of: directory.appending(path: "resources")),
            buildOutput: output, bwmHostBuild: set.bwmHostBuild, trackedSourceClean: true,
            capabilitiesVersion: PM5SourceBuildMetadata.read(at: source.directory).capabilitiesVersion)
    }

    func prepareFirmware(source: RetrievedFirmwareSource, set: FirmwareCompatibilitySet,
                         client: PreparedFirmwareClient, into directory: URL) async throws -> LocalFirmwareManifest {
        try source.identity.validate(against: set, approvedSources: approvedSources)
        try PM5SourceEvidence.verify(in: source.directory)
        try verifySourceRevision(source, environment: buildEnvironment)
        try client.verify(set: set, approvedSources: approvedSources)
        guard client.manifest.source == source.identity else { throw FirmwarePreparationError.sourceRevisionMismatch }
        let compiler = try await toolchain.acquire()
        let workspace = source.directory.deletingLastPathComponent()
        let buildCompiler = try ManagedARMToolchain.buildFacingCompiler(canonical: compiler, in: workspace)
        let cross = try ManagedARMToolchain.crossPrefix(for: buildCompiler)
        try FirmwareBuildProcess.run("/bin/sh", ["tools/mkversion.sh", "--force", "--undecided", source.directory.deletingLastPathComponent().appending(path: "version-evidence.c").path],
                                     in: source.directory, environment: buildEnvironment)
        guard try generatedSourceChecksum(in: source.directory) == client.manifest.sourceChecksum else {
            throw FirmwarePreparationError.clientVerificationFailed
        }
        try FirmwareBuildProcess.run("/usr/bin/make", Self.buildArguments(cross: cross, bwm: set.bwmHostBuild) + ["fullimage"],
                                     in: source.directory, environment: buildEnvironment)
        try verifySourceRevision(source, environment: buildEnvironment)
        let paths: [(FirmwareComponent, URL, String)] = [
            (.client, client.executable, "client/proxmark3"),
            (.clientResources, client.resources, "client/resources"),
            (.fullimage, source.directory.appending(path: "armsrc/obj/fullimage.elf"), "firmware/fullimage.elf")
        ]
        for (_, original, relative) in paths {
            let destination = directory.appending(path: relative)
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: original, to: destination)
        }
        var manifest = LocalFirmwareManifest(
            compatibilitySetIdentifier: set.identifier, source: source.identity,
            clientVersion: set.requiredClientVersion.description,
            deviceFirmwareVersion: set.requiredDeviceFirmwareVersion.description,
            components: try paths.map { try LocalFirmwareManifest.record($0.0, path: $0.2, in: directory) },
            preparationStatus: .verified, createdAt: .now)
        manifest.bwmHostBuild = set.bwmHostBuild
        manifest.mainBuild = try PM5MainBuildProvenance.capture(source: source, set: set,
            compiler: buildCompiler, fullimage: directory.appending(path: "firmware/fullimage.elf"))
        manifest.trackedSourceClean = true
        manifest.clientBuildOutput = client.manifest.buildOutput
        manifest.clientSourceChecksum = client.manifest.sourceChecksum
        try manifest.verify(in: directory, set: set, approvedSources: approvedSources)
        return manifest
    }

    private var buildEnvironment: [String: String] {
        ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
         "PKG_CONFIG_LIBDIR": "/nonexistent", "PKG_CONFIG_PATH": "/nonexistent"]
    }

    func verifySourceRevision(_ source: RetrievedFirmwareSource, environment: [String: String]) throws {
        let revision = try FirmwareBuildProcess.output("/usr/bin/git", ["rev-parse", "HEAD"],
                                                       in: source.directory, environment: environment)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let changes = try FirmwareBuildProcess.output("/usr/bin/git", ["status", "--porcelain", "--untracked-files=no"],
                                                     in: source.directory, environment: environment)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard revision == source.identity.revision, changes.isEmpty else {
            throw FirmwarePreparationError.sourceRevisionMismatch
        }
    }

    private func generatedSourceChecksum(in directory: URL) throws -> String {
        let text = try String(contentsOf: directory.deletingLastPathComponent().appending(path: "version-evidence.c"), encoding: .utf8)
        let expression = try NSRegularExpression(pattern: #""([0-9A-Fa-f]{9})""#)
        let matches = expression.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard matches.count == 1, let range = Range(matches[0].range(at: 1), in: text) else {
            throw FirmwarePreparationError.clientVerificationFailed
        }
        return String(text[range])
    }
}
