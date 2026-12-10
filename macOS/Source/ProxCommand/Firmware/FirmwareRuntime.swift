import CryptoKit
import Foundation

enum FirmwareComponent: String, Codable, CaseIterable {
    case client
    case fullimage
    case bootrom
    case clientResources
}

struct FirmwareComponentRecord: Codable, Equatable {
    let component: FirmwareComponent
    let relativePath: String
    let sha256: String
}

enum FirmwarePreparationStatus: String, Codable {
    case prepared
    case verified
}

struct LocalFirmwareManifest: Codable, Equatable {
    let compatibilitySetIdentifier: String
    let source: FirmwareSourceIdentity
    let clientVersion: String
    let deviceFirmwareVersion: String
    let components: [FirmwareComponentRecord]
    let preparationStatus: FirmwarePreparationStatus
    let createdAt: Date
    var bwmHostBuild: Bool? = nil
    var mainBuild: PM5MainBuildProvenance? = nil
    var trackedSourceClean: Bool? = nil
    var toolchainVersion: String? = nil
    var clientBuildOutput: String? = nil
    var clientSourceChecksum: String? = nil
    var lz4Revision: String? = nil
    var clientDynamicLibraries: String? = nil

    func verify(in directory: URL, set: FirmwareCompatibilitySet, approvedSources: [FirmwareSourceIdentity] = [.supported]) throws {
        try source.validate(against: set, approvedSources: approvedSources)
        guard (bwmHostBuild ?? false) == set.bwmHostBuild, compatibilitySetIdentifier == set.identifier,
              preparationStatus == .verified,
              IcemanReleaseVersion.normalize(clientVersion) == set.requiredClientVersion,
              IcemanReleaseVersion.normalize(deviceFirmwareVersion) == set.requiredDeviceFirmwareVersion,
              Set(components.map(\.component)).isSuperset(of: [.client, .fullimage, .clientResources]),
              Set(components.map(\.component)).count == components.count else {
            throw FirmwarePreparationError.missingComponent
        }
        if let mainBuild {
            try mainBuild.verify(source: source, set: set, fullimageHash: components.first { $0.component == .fullimage }?.sha256)
        } else if set.bwmHostBuild { throw FirmwarePreparationError.invalidFullimage }
        for component in components {
            let path = directory.appending(path: component.relativePath).standardizedFileURL
            guard path.path.hasPrefix(directory.standardizedFileURL.path + "/"),
                  FileManager.default.fileExists(atPath: path.path) else {
                throw FirmwarePreparationError.missingComponent
            }
            guard try Self.sha256(of: path) == component.sha256 else {
                throw FirmwarePreparationError.integrityMismatch
            }
        }
    }

    static func sha256(of file: URL) throws -> String {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory), isDirectory.boolValue {
            let root = file.standardizedFileURL.path + "/"
            let files = (FileManager.default.enumerator(at: file, includingPropertiesForKeys: [.isRegularFileKey])?.allObjects as? [URL] ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
                .sorted { $0.path < $1.path }
            let listing = try files.map { item in
                String(item.standardizedFileURL.path.dropFirst(root.count)) + ":" + (try sha256(of: item))
            }.joined(separator: "\n")
            return SHA256.hash(data: Data(listing.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        let bytes = try Data(contentsOf: file)
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    static func record(_ component: FirmwareComponent, path: String, in directory: URL) throws -> FirmwareComponentRecord {
        let file = directory.appending(path: path)
        guard FileManager.default.fileExists(atPath: file.path) else { throw FirmwarePreparationError.missingComponent }
        return FirmwareComponentRecord(component: component, relativePath: path, sha256: try sha256(of: file))
    }
}

protocol FirmwareCompatibilityPreparing {
    func prepare(source: RetrievedFirmwareSource, set: FirmwareCompatibilitySet, into directory: URL) async throws -> LocalFirmwareManifest
}

struct LocalPM5CompatibilityPreparer: FirmwareCompatibilityPreparing {
    var toolchain: ManagedARMToolchain = .applicationSupport
    var lz4: ManagedLZ4 = .applicationSupport
    var approvedSources: [FirmwareSourceIdentity] = [.supported]

    static func buildArguments(cross: String, bwm: Bool = false) -> [String] {
        ["-j2", "PLATFORM=PM5", "CROSS=" + cross, "CC=/usr/bin/clang", "CXX=/usr/bin/clang++", "USE_BREW=0", "USE_MACPORTS=0", "SKIPQT=1", "SKIPPYTHON=1", "SKIPGD=1", "SKIPBT=1", "SKIPREADLINE=1", "SKIPLINENOISE=1", "SKIPLUASYSTEM=1", "SKIPJANSSONSYSTEM=1", "SKIPWHEREAMISYSTEM=1"] + [bwm ? "PLATFORM_EXTRAS=BWM" : "PLATFORM_EXTRAS="]
    }

    static func clientBuildArguments(cross: String, lz4Library: URL, bwm: Bool = false) -> [String] {
        buildArguments(cross: cross, bwm: bwm) + ["INCLUDES=-I" + lz4Library.path, "MYLDFLAGS=-L" + lz4Library.path, "client"]
    }

    func prepare(source: RetrievedFirmwareSource, set: FirmwareCompatibilitySet, into directory: URL) async throws -> LocalFirmwareManifest {
        try source.identity.validate(against: set, approvedSources: approvedSources)
        guard source.identity.platform == "PM5" else { throw FirmwarePreparationError.unsupportedSource }
        try PM5SourceEvidence.verify(in: source.directory)
        let compiler = try await toolchain.acquire()
        let workspace = source.directory.deletingLastPathComponent()
        let buildCompiler = try ManagedARMToolchain.buildFacingCompiler(canonical: compiler, in: workspace)
        let cross = try ManagedARMToolchain.crossPrefix(for: buildCompiler)
        let lz4Library = try lz4.build(in: workspace)
        let environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": FileManager.default.homeDirectoryForCurrentUser.path, "PKG_CONFIG_LIBDIR": "/nonexistent", "PKG_CONFIG_PATH": "/nonexistent"]
        let revision = try FirmwareBuildProcess.output("/usr/bin/git", ["rev-parse", "HEAD"], in: source.directory, environment: environment)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard revision == source.identity.revision else { throw FirmwarePreparationError.sourceRevisionMismatch }
        try verifySourceRevision(source, environment: environment)
        try FirmwareBuildProcess.run("/bin/sh", ["tools/mkversion.sh", "--force", "--undecided", source.directory.deletingLastPathComponent().appending(path: "version-evidence.c").path], in: source.directory, environment: environment)
        try FirmwareBuildProcess.run("/usr/bin/make", Self.buildArguments(cross: cross, bwm: set.bwmHostBuild) + ["fullimage"], in: source.directory, environment: environment)
        try FirmwareBuildProcess.run("/usr/bin/make", Self.clientBuildArguments(cross: cross, lz4Library: lz4Library, bwm: set.bwmHostBuild), in: source.directory, environment: environment)
        try verifySourceRevision(source, environment: environment)
        let paths: [(FirmwareComponent, String, String)] = [
            (.client, "client/proxmark3", "client/proxmark3"),
            (.fullimage, "armsrc/obj/fullimage.elf", "firmware/fullimage.elf"),
            (.clientResources, "client/resources", "client/resources")
        ]
        for (_, input, output) in paths {
            let origin = source.directory.appending(path: input)
            let destination = directory.appending(path: output)
            guard FileManager.default.fileExists(atPath: origin.path) else { throw FirmwarePreparationError.missingComponent }
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: origin, to: destination)
        }
        let version = try FirmwareBuildProcess.output(directory.appending(path: "client/proxmark3").path, ["--version"], in: directory.appending(path: "client"))
        let versionSource = try String(contentsOf: source.directory.deletingLastPathComponent().appending(path: "version-evidence.c"), encoding: .utf8)
        let checksumPattern = try NSRegularExpression(pattern: #""([0-9A-Fa-f]{9})""#)
        let matches = checksumPattern.matches(in: versionSource, range: NSRange(versionSource.startIndex..., in: versionSource))
        guard matches.count == 1, let range = Range(matches[0].range(at: 1), in: versionSource),
              LocalFirmwareClientVerifier.matches(version, set: set, sourceChecksum: String(versionSource[range]), allowUndecided: true) else {
            throw FirmwarePreparationError.clientVerificationFailed
        }
        let linked = try FirmwareBuildProcess.output("/usr/bin/otool", ["-L", directory.appending(path: "client/proxmark3").path], in: directory)
        let dependencies = linked.components(separatedBy: .newlines).dropFirst().filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard dependencies.allSatisfy({ line in
            let path = line.trimmingCharacters(in: .whitespaces).components(separatedBy: .whitespaces).first ?? ""
            return path.hasPrefix("/usr/lib/") || path.hasPrefix("/System/Library/")
        }) else { throw FirmwarePreparationError.clientVerificationFailed }
        var manifest = LocalFirmwareManifest(
            compatibilitySetIdentifier: set.identifier,
            source: source.identity,
            clientVersion: set.release.version.description,
            deviceFirmwareVersion: set.release.version.description,
            components: try paths.map { try LocalFirmwareManifest.record($0.0, path: $0.2, in: directory) },
            preparationStatus: .verified,
            createdAt: .now
        )
        manifest.trackedSourceClean = true
        manifest.bwmHostBuild = set.bwmHostBuild
        manifest.mainBuild = try PM5MainBuildProvenance.capture(source: source, set: set,
            compiler: buildCompiler, fullimage: directory.appending(path: "firmware/fullimage.elf"))
        manifest.toolchainVersion = "13.3.Rel1"
        manifest.clientBuildOutput = version
        manifest.clientSourceChecksum = String(versionSource[range])
        manifest.lz4Revision = ManagedLZ4.revision
        manifest.clientDynamicLibraries = linked
        try manifest.verify(in: directory, set: set, approvedSources: approvedSources)
        return manifest
    }
}

struct InstalledFirmwareRuntime: Equatable {
    let directory: URL
    let manifest: LocalFirmwareManifest

    var clientURL: URL {
        directory.appending(path: manifest.components.first { $0.component == .client }!.relativePath)
    }

    var fullimageURL: URL {
        directory.appending(path: manifest.components.first { $0.component == .fullimage }!.relativePath)
    }
}

struct FirmwareRuntimeStore {
    let root: URL
    let approvedSources: [FirmwareSourceIdentity]

    init(root: URL, approvedSources: [FirmwareSourceIdentity] = [.supported]) {
        self.root = root
        self.approvedSources = approvedSources
    }

    static var applicationSupport: Self {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "ProxCmdCommunity/Device Runtimes/Proxmark5")
        return Self(root: root)
    }

    func install(staged directory: URL, manifest: LocalFirmwareManifest, set: FirmwareCompatibilitySet) throws -> InstalledFirmwareRuntime {
        try manifest.verify(in: directory, set: set, approvedSources: approvedSources)
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        let destination = root.appending(path: set.storageIdentifier)
        guard !manager.fileExists(atPath: destination.path) else {
            let existing = InstalledFirmwareRuntime(directory: destination, manifest: try loadManifest(in: destination))
            try existing.manifest.verify(in: destination, set: set, approvedSources: approvedSources)
            guard existing.manifest.source == manifest.source else { throw FirmwarePreparationError.sourceRevisionMismatch }
            return existing
        }
        let encoded = try JSONEncoder().encode(manifest)
        try encoded.write(to: directory.appending(path: "manifest.json"), options: .atomic)
        do {
            try manager.moveItem(at: directory, to: destination)
        } catch {
            throw FirmwarePreparationError.runtimeInstallFailed
        }
        return InstalledFirmwareRuntime(directory: destination, manifest: manifest)
    }

    func activate(_ runtime: InstalledFirmwareRuntime, set: FirmwareCompatibilitySet) throws {
        try runtime.manifest.verify(in: runtime.directory, set: set, approvedSources: approvedSources)
        let pointer = root.appending(path: "active-runtime.txt")
        guard runtime.directory.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path else {
            throw FirmwarePreparationError.runtimeActivationFailed
        }
        do {
            try Data(runtime.directory.lastPathComponent.utf8).write(to: pointer, options: .atomic)
        } catch {
            throw FirmwarePreparationError.runtimeActivationFailed
        }
    }

    func active(set: FirmwareCompatibilitySet) throws -> InstalledFirmwareRuntime? {
        let pointer = root.appending(path: "active-runtime.txt")
        guard let name = try? String(contentsOf: pointer, encoding: .utf8),
              name == (set.storageIdentifier) else { return nil }
        return try retained(set: set)
    }

    func retained(set: FirmwareCompatibilitySet) throws -> InstalledFirmwareRuntime? {
        let name = set.storageIdentifier
        let directory = root.appending(path: name)
        guard FileManager.default.fileExists(atPath: directory.appending(path: "manifest.json").path) else { return nil }
        let manifest = try loadManifest(in: directory)
        try manifest.verify(in: directory, set: set, approvedSources: approvedSources)
        return InstalledFirmwareRuntime(directory: directory, manifest: manifest)
    }

    @discardableResult
    func delete(set: FirmwareCompatibilitySet, confirmed: Bool, isInUse: Bool) throws -> Bool {
        guard confirmed else { return false }
        guard !isInUse else { throw FirmwarePreparationError.runtimeInUse }
        guard let runtime = try retained(set: set) else { return false }
        guard runtime.directory.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path else {
            throw FirmwarePreparationError.runtimeInstallFailed
        }
        try FileManager.default.removeItem(at: runtime.directory)
        let pointer = root.appending(path: "active-runtime.txt")
        if (try? String(contentsOf: pointer, encoding: .utf8)) == (set.storageIdentifier) {
            try FileManager.default.removeItem(at: pointer)
        }
        return true
    }

    private func loadManifest(in directory: URL) throws -> LocalFirmwareManifest {
        let data = try Data(contentsOf: directory.appending(path: "manifest.json"))
        return try JSONDecoder().decode(LocalFirmwareManifest.self, from: data)
    }
}
