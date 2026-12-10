import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct FirmwarePreparationServiceTests {
    private let set = FirmwareCatalog.local.latestSupported

    @Test func unapprovedCurrentUpdateCannotStartPreparation() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = FirmwarePreparationService(
            acquirer: FixtureSourceAcquirer(result: .failure(.sourceUnavailable)),
            preparer: FixturePreparer(failure: .buildFailed),
            store: FirmwareRuntimeStore(root: root.appending(path: "installed")),
            clientVerifier: FixtureClientVerifier(failure: nil)
        )
        do {
            _ = try await service.prepareLatestSupported(workspace: root.appending(path: "work"))
            Issue.record("Unapproved PM5 update preparation succeeded")
        } catch {
            #expect(error as? FirmwarePreparationError == .unsupportedSource)
        }
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "work").path))
    }

    @Test func simulatedPreparationInstallsMatchingRuntimeBeforeActivation() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = FirmwareRuntimeStore(root: root.appending(path: "installed"))
        let service = FirmwarePreparationService(
            acquirer: FixtureSourceAcquirer(result: .success(RetrievedFirmwareSource(identity: .supported, directory: root.appending(path: "fixture-source")))),
            preparer: FixturePreparer(failure: nil),
            store: store,
            clientVerifier: FixtureClientVerifier(failure: nil)
        )
        let active = try await service.prepare(set: set, source: .supported,
                                               workspace: root.appending(path: "work"))
        try active.verify(set: set)
        #expect(try store.active(set: set)?.manifest.compatibilitySetIdentifier == set.identifier)
        #expect(try store.retained(set: set)?.manifest.source == .supported)
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "work").path))
    }

    @Test func approvedRestorePreparationIsIndependentOfInstalledBuildAndCanBeCached() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = FirmwareRuntimeStore(root: root.appending(path: "installed"))
        let service = FirmwarePreparationService(
            acquirer: FixtureSourceAcquirer(result: .success(RetrievedFirmwareSource(identity: .supported, directory: root.appending(path: "source")))),
            preparer: FixturePreparer(failure: nil),
            store: store,
            clientVerifier: FixtureClientVerifier(failure: nil)
        )
        let prepared = try await service.prepareRuntime(set: set, workspace: root.appending(path: "initial"))
        #expect(prepared.manifest.source == .supported)
        #expect(prepared.manifest.clientVersion == set.requiredClientVersion.description)
        #expect(try store.retained(set: set)?.manifest.source == .supported)
        #expect(try store.active(set: set) == nil)
        let cachedService = FirmwarePreparationService(
            acquirer: FixtureSourceAcquirer(result: .failure(.sourceUnavailable)),
            preparer: FixturePreparer(failure: .buildFailed),
            store: store,
            clientVerifier: FixtureClientVerifier(failure: nil)
        )
        let active = try await cachedService.prepare(set: set, source: .supported,
                                                     workspace: root.appending(path: "unused"))
        try active.verify(set: set)
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "unused").path))
    }

    @Test func productionStyleDirectoryURLActivatesRetainedRuntime() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let runtimeRoot = URL(fileURLWithPath: root.path + "/ProxCommand/Device Runtimes/Proxmark5", isDirectory: false)
        let store = FirmwareRuntimeStore(root: runtimeRoot)
        let service = FirmwarePreparationService(
            acquirer: FixtureSourceAcquirer(result: .success(RetrievedFirmwareSource(identity: .supported, directory: root.appending(path: "source")))),
            preparer: FixturePreparer(failure: nil),
            store: store,
            clientVerifier: FixtureClientVerifier(failure: nil)
        )
        let prepared = try await service.prepareRuntime(set: set, workspace: root.appending(path: "work"))
        #expect(prepared.directory.deletingLastPathComponent().standardizedFileURL.path == runtimeRoot.standardizedFileURL.path)
        #expect(prepared.directory.deletingLastPathComponent().standardizedFileURL != runtimeRoot.standardizedFileURL)
        let active = try FirmwareRuntimeActivator(store: store, verifier: FixtureClientVerifier(failure: nil)).activate(prepared, set: set)
        try active.verify(set: set)
        #expect(try store.active(set: set) != nil)
    }

    @Test func sourceAndBuildFailuresLeaveNoActiveRuntime() async {
        for failure in [FirmwarePreparationError.sourceUnavailable, .incompleteSource, .buildFailed] {
            let root = temporaryRoot()
            defer { try? FileManager.default.removeItem(at: root) }
            let sourceFailure = failure == .buildFailed ? nil : failure
            let service = FirmwarePreparationService(
                acquirer: FixtureSourceAcquirer(result: sourceFailure.map { .failure($0) } ?? .success(RetrievedFirmwareSource(identity: .supported, directory: root.appending(path: "source")))),
                preparer: FixturePreparer(failure: failure == .buildFailed ? failure : nil),
                store: FirmwareRuntimeStore(root: root.appending(path: "installed")),
                clientVerifier: FixtureClientVerifier(failure: nil)
            )
            do {
                _ = try await service.prepare(set: set, workspace: root.appending(path: "work"))
                Issue.record("Preparation unexpectedly succeeded")
            } catch {
                #expect(error as? FirmwarePreparationError == failure)
            }
            #expect((try? service.store.active(set: set)) == nil)
            #expect((try? service.store.retained(set: set)) == nil)
        }
    }

    @Test func clientFailurePreventsActivation() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = FirmwareRuntimeStore(root: root.appending(path: "installed"))
        let service = FirmwarePreparationService(
            acquirer: FixtureSourceAcquirer(result: .success(RetrievedFirmwareSource(identity: .supported, directory: root.appending(path: "source")))),
            preparer: FixturePreparer(failure: nil),
            store: store,
            clientVerifier: FixtureClientVerifier(failure: .clientVerificationFailed)
        )
        do {
            _ = try await service.prepare(set: set, workspace: root.appending(path: "work"))
            Issue.record("Activation unexpectedly succeeded")
        } catch {
            #expect(error as? FirmwarePreparationError == .clientVerificationFailed)
        }
        #expect(try store.active(set: set) == nil)
        #expect(try store.retained(set: set) == nil)
    }

    private func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }

    private struct FixtureSourceAcquirer: FirmwareSourceAcquiring {
        let result: Result<RetrievedFirmwareSource, FirmwarePreparationError>

        func acquire(_ identity: FirmwareSourceIdentity, into directory: URL) async throws -> RetrievedFirmwareSource {
            try identity.validate(against: FirmwareCatalog.local.latestSupported)
            return try result.get()
        }
    }

    private struct FixturePreparer: FirmwareCompatibilityPreparing {
        let failure: FirmwarePreparationError?

        func prepare(source: RetrievedFirmwareSource, set: FirmwareCompatibilitySet, into directory: URL) async throws -> LocalFirmwareManifest {
            if let failure { throw failure }
            let paths: [(FirmwareComponent, String)] = [
                (.client, "client/proxmark3"),
                (.fullimage, "firmware/fullimage.elf"),
                (.bootrom, "firmware/bootrom.elf"),
                (.clientResources, "client/resources.txt")
            ]
            for (_, path) in paths {
                let file = directory.appending(path: path)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(path.utf8).write(to: file)
            }
            return LocalFirmwareManifest(
                compatibilitySetIdentifier: set.identifier,
                source: source.identity,
                clientVersion: "v4.23346",
                deviceFirmwareVersion: "v4.23346",
                components: try paths.map { component, path in
                    try LocalFirmwareManifest.record(component, path: path, in: directory)
                },
                preparationStatus: .verified,
                createdAt: .now
            )
        }
    }

    private struct FixtureClientVerifier: FirmwareClientVerifying {
        let failure: FirmwarePreparationError?

        func verify(_ runtime: InstalledFirmwareRuntime, set: FirmwareCompatibilitySet) throws {
            if let failure { throw failure }
            try runtime.manifest.verify(in: runtime.directory, set: set)
        }
    }
}
