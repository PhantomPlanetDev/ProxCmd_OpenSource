import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct FirmwareComponentSeparationTests {
    @Test func preparedUndecidedClientUsesSameStrictIdentityRulesInUIAndExecutor() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "PreparedIdentity-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appending(path: "resources"), withIntermediateDirectories: true)
        let executable = root.appending(path: "proxmark3")
        let output = "Client: Iceman/master/v4.23346-suspect 2026-09-18 00:22:18 9ce8a4b6c compiler: Clang/LLVM"
        try ("#!/bin/sh\nprintf '" + output + "\\n'\n").write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let set = FirmwareRestoreCatalog.frostyBWM.approved[0].set
        var manifest = PreparedFirmwareClientManifest(source: .supported, version: "v4.23346", sourceChecksum: "9ce8a4b6c",
            executableHash: try LocalFirmwareManifest.sha256(of: executable),
            resourcesHash: try LocalFirmwareManifest.sha256(of: root.appending(path: "resources")),
            buildOutput: output, bwmHostBuild: true, trackedSourceClean: true, capabilitiesVersion: 11)
        let client = PreparedFirmwareClient(directory: root, manifest: manifest)
        try client.verify(set: set, approvedSources: [.supported])
        #expect(FirmwareClientStatus.preparedClient(client, set: set)?.validatedForInstall == true)
        #expect(client.verificationDetails(set: set).contains(executable.path))
        #expect(client.verificationDetails(set: set).contains("Capabilities Version: 11"))
        manifest.trackedSourceClean = false
        let unclean = PreparedFirmwareClient(directory: root, manifest: manifest)
        #expect(FirmwareClientStatus.preparedClient(unclean, set: set)?.validatedForInstall == false)
        #expect(throws: Error.self) { try unclean.verify(set: set, approvedSources: [.supported]) }
        #expect(FirmwareClientStatus.preparedClient(client, set: FirmwareCatalog.local.latestSupported)?.validatedForInstall == false)
        try "changed".write(to: executable, atomically: true, encoding: .utf8)
        #expect(FirmwareClientStatus.preparedClient(client, set: set)?.validatedForInstall == false)
        do {
            try client.verify(set: set, approvedSources: [.supported])
            Issue.record("A changed client passed verification")
        } catch {
            #expect(error.localizedDescription.contains("integrity"))
            #expect(error.localizedDescription.contains(executable.path))
            #expect(error.localizedDescription.contains("Expected version: v4.23346"))
            #expect(error.localizedDescription.contains(FirmwareSourceIdentity.supported.revision))
        }
    }

    @Test func clientAndFirmwarePreparationRemainSeparateAndVersionPinned() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "FirmwareSplit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let set = FirmwareCatalog.local.latestSupported
        let builder = FixtureComponentBuilder()
        let approved: [FirmwareSourceIdentity] = [.supported]
        let service = FirmwareComponentPreparationService(
            acquirer: FixtureSourceAcquirer(), builder: builder,
            clientStore: PreparedFirmwareClientStore(root: root.appending(path: "clients"), approvedSources: approved),
            runtimeStore: FirmwareRuntimeStore(root: root.appending(path: "runtimes"), approvedSources: approved),
            verifier: FixtureClientVerifier())

        let client = try await service.prepareClient(set: set, source: .supported,
                                                     workspace: root.appending(path: "client-work"))
        #expect(builder.clientBuilds == 1)
        #expect(builder.firmwareBuilds == 0)
        #expect(FileManager.default.fileExists(atPath: client.executable.path))
        #expect(!FileManager.default.fileExists(atPath: service.runtimeStore.root.appending(path: "v4.23346").path))
        try client.verify(set: set, approvedSources: approved)

        let runtime = try await service.prepareFirmware(set: set, source: .supported, client: client,
                                                        workspace: root.appending(path: "firmware-work"))
        #expect(builder.clientBuilds == 1)
        #expect(builder.firmwareBuilds == 1)
        #expect(runtime.runtime.manifest.clientSourceChecksum == "9ce8a4b6c")
        #expect(try service.clientStore.retained(set: set)?.manifest.executableHash == client.manifest.executableHash)
        #expect(try service.runtimeStore.retained(set: set) != nil)
        #expect(LocalFirmwareClientVerifier.matches(builder.versionOutput, set: set, sourceChecksum: "9ce8a4b6c"))
        #expect(LocalFirmwareClientVerifier.matches("Client: Iceman/HEAD/v4.23346 9ce8a4b6c",
                                                    set: set, sourceChecksum: "9ce8a4b6c"))
        #expect(LocalFirmwareClientVerifier.matches(
            "[=] Session log /tmp/example\nClient: Iceman/HEAD/v4.23346 2026-09-23 16:55:59 9ce8a4b6c compiler: Clang/LLVM",
            set: set, sourceChecksum: "9ce8a4b6c"))
        #expect(!LocalFirmwareClientVerifier.matches(
            "Client: Iceman/HEAD/v4.23346 2026-09-23 16:55:59 000000000 compiler: Clang/LLVM",
            set: set, sourceChecksum: "9ce8a4b6c"))
        #expect(!LocalFirmwareClientVerifier.matches(builder.versionOutput, set: set, sourceChecksum: "dc0110c29"))
        #expect(!LocalFirmwareClientVerifier.matches("Client: Iceman/master/v4.21611 9ce8a4b6c",
                                                    set: set, sourceChecksum: "9ce8a4b6c"))
    }
}

@MainActor
private final class FixtureComponentBuilder: FirmwareComponentBuilding {
    var clientBuilds = 0
    var firmwareBuilds = 0
    let versionOutput = "Client: Iceman/master/v4.23346 9ce8a4b6c\n"

    func prepareClient(source: RetrievedFirmwareSource, set: FirmwareCompatibilitySet,
                       into directory: URL) async throws -> PreparedFirmwareClientManifest {
        clientBuilds += 1
        let executable = directory.appending(path: "proxmark3")
        let resources = directory.appending(path: "resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try "#!/bin/sh\nprintf 'Client: Iceman/master/v4.23346 9ce8a4b6c\\n'\n"
            .write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        try Data("fixture".utf8).write(to: resources.appending(path: "resource.txt"))
        return PreparedFirmwareClientManifest(
            source: source.identity, version: set.requiredClientVersion.description,
            sourceChecksum: "9ce8a4b6c",
            executableHash: try LocalFirmwareManifest.sha256(of: executable),
            resourcesHash: try LocalFirmwareManifest.sha256(of: resources),
            buildOutput: versionOutput)
    }

    func prepareFirmware(source: RetrievedFirmwareSource, set: FirmwareCompatibilitySet,
                         client: PreparedFirmwareClient, into directory: URL) async throws -> LocalFirmwareManifest {
        firmwareBuilds += 1
        let paths: [(FirmwareComponent, String)] = [
            (.client, "client/proxmark3"), (.clientResources, "client/resources"),
            (.bootrom, "firmware/bootrom.elf"), (.fullimage, "firmware/fullimage.elf")
        ]
        for (_, path) in paths {
            let destination = directory.appending(path: path)
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if path == "client/proxmark3" {
                try FileManager.default.copyItem(at: client.executable, to: destination)
            } else if path == "client/resources" {
                try FileManager.default.copyItem(at: client.resources, to: destination)
            } else {
                try Data(path.utf8).write(to: destination)
            }
        }
        var manifest = LocalFirmwareManifest(
            compatibilitySetIdentifier: set.identifier, source: source.identity,
            clientVersion: set.requiredClientVersion.description,
            deviceFirmwareVersion: set.requiredDeviceFirmwareVersion.description,
            components: try paths.map { try LocalFirmwareManifest.record($0.0, path: $0.1, in: directory) },
            preparationStatus: .verified, createdAt: .now)
        manifest.clientBuildOutput = client.manifest.buildOutput
        manifest.clientSourceChecksum = client.manifest.sourceChecksum
        return manifest
    }
}

private struct FixtureSourceAcquirer: FirmwareSourceAcquiring {
    func acquire(_ identity: FirmwareSourceIdentity, into directory: URL) async throws -> RetrievedFirmwareSource {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return RetrievedFirmwareSource(identity: identity, directory: directory)
    }
}

private struct FixtureClientVerifier: FirmwareClientVerifying {
    func verify(_ runtime: InstalledFirmwareRuntime, set: FirmwareCompatibilitySet) throws {
        try runtime.manifest.verify(in: runtime.directory, set: set, approvedSources: [.supported])
    }
}
