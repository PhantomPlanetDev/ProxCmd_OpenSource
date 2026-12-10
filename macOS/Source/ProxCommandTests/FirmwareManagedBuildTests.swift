import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct FirmwareManagedBuildTests {
    @Test func toolchainPinsArchitectureVersionAndChecksum() throws {
        let arm = try ARMToolchainDistribution.selected(for: "arm64")
        let intel = try ARMToolchainDistribution.selected(for: "x86_64")
        #expect(arm.version == "13.3.Rel1")
        #expect(intel.version == arm.version)
        #expect(arm.url.absoluteString.contains("darwin-arm64"))
        #expect(intel.url.absoluteString.contains("darwin-x86_64"))
        #expect(arm.sha256.count == 64)
        #expect(intel.sha256.count == 64)
        #expect(throws: FirmwarePreparationError.unsupportedArchitecture) {
            try ARMToolchainDistribution.selected(for: "other")
        }
    }

    @Test func corruptedToolchainAndUnmanagedCompilerAreRejected() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("partial".utf8).write(to: file)
        #expect(throws: FirmwarePreparationError.toolchainIntegrityFailed) {
            try ManagedARMToolchain.verifyArchive(file, distribution: ARMToolchainDistribution.selected(for: "arm64"))
        }
        #expect(throws: FirmwarePreparationError.toolchainUnavailable) {
            try ManagedARMToolchain.crossPrefix(for: URL(fileURLWithPath: "/opt/homebrew/bin/arm-none-eabi-gcc"))
        }
        #expect(try ManagedARMToolchain.crossPrefix(for: URL(fileURLWithPath: "/tmp/ARM-GNU/13.3.Rel1/arm64/bin/arm-none-eabi-gcc")) == "/tmp/ARM-GNU/13.3.Rel1/arm64/bin/arm-none-eabi-")
    }

    @Test func verifiedCanonicalToolchainWithSpacesHasSpaceFreeBuildAlias() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let canonical = root.appending(path: "Application Support/ProxCommand/Build Tools/ARM-GNU/13.3.Rel1/arm64/bin/arm-none-eabi-gcc")
        try FileManager.default.createDirectory(at: canonical.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("compiler".utf8).write(to: canonical)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: canonical.path)
        let workspace = root.appending(path: "build")
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        let alias = try ManagedARMToolchain.buildFacingCompiler(canonical: canonical, in: workspace)
        #expect(!alias.path.contains(" "))
        #expect(alias.resolvingSymlinksInPath().standardizedFileURL == canonical.standardizedFileURL)
        #expect(try ManagedARMToolchain.crossPrefix(for: alias).hasPrefix(workspace.path))
    }

    @Test func lz4UsesPinnedUpstreamSourceAndRejectsInvalidCache() throws {
        #expect(ManagedLZ4.repository == "https://android.googlesource.com/platform/external/lz4")
        #expect(ManagedLZ4.tag == "platform-tools-30.0.2")
        #expect(ManagedLZ4.revision.count == 40)
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cached = root.appending(path: "cache/" + ManagedLZ4.tag + "/" + ManagedLZ4.revision + "/.git")
        try FileManager.default.createDirectory(at: cached, withIntermediateDirectories: true)
        let workspace = root.appending(path: "work")
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        #expect(throws: (any Error).self) {
            try ManagedLZ4(root: root.appending(path: "cache")).build(in: workspace)
        }
        #expect(!FileManager.default.fileExists(atPath: workspace.appending(path: "managed-lz4/lib/liblz4.a").path))
    }

    @Test func lz4IncludeFlagPreservesUpstreamSubprojectIncludes() {
        let arguments = LocalPM5CompatibilityPreparer.clientBuildArguments(
            cross: "/tmp/ARM-GNU/bin/arm-none-eabi-",
            lz4Library: URL(fileURLWithPath: "/tmp/managed-lz4/lib")
        )
        let firmwareArguments = LocalPM5CompatibilityPreparer.buildArguments(cross: "/tmp/ARM-GNU/bin/arm-none-eabi-")
        #expect(arguments.contains("INCLUDES=-I/tmp/managed-lz4/lib"))
        #expect(arguments.contains("MYLDFLAGS=-L/tmp/managed-lz4/lib"))
        #expect(!arguments.contains { $0.hasPrefix("MYINCLUDES=") })
        #expect(arguments.contains("USE_BREW=0"))
        #expect(arguments.contains("PLATFORM=PM5"))
        #expect(!firmwareArguments.contains { $0.hasPrefix("INCLUDES=") || $0.hasPrefix("MYLDFLAGS=") })
    }

    @Test func verifiedVersionsCoexistAndSelectionRequiresSourceApproval() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixtureSource = FirmwareSourceIdentity(
            repository: FirmwareSourceIdentity.supported.repository,
            tag: "v4.23345",
            revision: String(repeating: "1", count: 40),
            platform: "PM5"
        )
        let fixtureVersion = IcemanReleaseVersion(major: 4, release: 23345)
        let fixtureSet = FirmwareCompatibilitySet(
            identifier: "test-pm5-v4.23345",
            release: SupportedFirmwareRelease(version: fixtureVersion, nickname: "Test Fixture", releaseDate: "2026-09-01", upstreamRevision: "1111111", targetHardware: .proxmark5),
            requiredClientVersion: fixtureVersion,
            requiredDeviceFirmwareVersion: fixtureVersion,
            package: nil
        )
        let store = FirmwareRuntimeStore(root: root.appending(path: "installed"), approvedSources: [.supported, fixtureSource])
        let targetSet = FirmwareCatalog.local.latestSupported
        let older = try store.install(staged: staged(root, set: fixtureSet, source: fixtureSource), manifest: manifest(root, set: fixtureSet, source: fixtureSource), set: fixtureSet)
        let target = try store.install(staged: staged(root, set: targetSet, source: .supported), manifest: manifest(root, set: targetSet, source: .supported), set: targetSet)
        try store.activate(target, set: targetSet)
        #expect(older.directory != target.directory)
        #expect(try store.active(set: targetSet)?.manifest.source == .supported)
        #expect(try store.retained(set: targetSet)?.manifest.source == .supported)
        #expect(try store.retained(set: fixtureSet)?.manifest.source == fixtureSource)
        #expect(try store.retained(set: fixtureSet)?.manifest.clientVersion == fixtureVersion.description)
        #expect(try store.active(set: fixtureSet) == nil)
        #expect(throws: FirmwarePreparationError.unsupportedSource) {
            try FirmwareRuntimeStore(root: store.root).retained(set: fixtureSet)
        }
        let broken = root.appending(path: "broken")
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        #expect(throws: FirmwarePreparationError.missingComponent) {
            try store.install(staged: broken, manifest: manifest(root, set: targetSet, source: .supported), set: targetSet)
        }
        #expect(try store.retained(set: fixtureSet)?.manifest.source == fixtureSource)
    }

    private func staged(_ root: URL, set: FirmwareCompatibilitySet, source: FirmwareSourceIdentity) throws -> URL {
        let directory = root.appending(path: "stage-" + set.identifier)
        for path in ["client/proxmark3", "firmware/fullimage.elf", "firmware/bootrom.elf", "client/resources.txt"] {
            let file = directory.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data((set.identifier + path).utf8).write(to: file)
        }
        return directory
    }

    private func manifest(_ root: URL, set: FirmwareCompatibilitySet, source: FirmwareSourceIdentity) throws -> LocalFirmwareManifest {
        let directory = root.appending(path: "stage-" + set.identifier)
        let items: [(FirmwareComponent, String)] = [(.client, "client/proxmark3"), (.fullimage, "firmware/fullimage.elf"), (.bootrom, "firmware/bootrom.elf"), (.clientResources, "client/resources.txt")]
        return LocalFirmwareManifest(compatibilitySetIdentifier: set.identifier, source: source, clientVersion: set.release.version.description, deviceFirmwareVersion: set.release.version.description, components: try items.map { try LocalFirmwareManifest.record($0.0, path: $0.1, in: directory) }, preparationStatus: .verified, createdAt: .now)
    }
}
