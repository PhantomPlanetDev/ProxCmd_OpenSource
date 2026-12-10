import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct FirmwareLocalIntegrationTests {
    @Test func prepareAndVerifyOfficialClientOnlyOnHost() async throws {
        guard FileManager.default.fileExists(atPath: "/tmp/ProxCmd-client-only-integration") else { return }
        let root = FileManager.default.temporaryDirectory.appending(path: "ProxCmd-ClientInvestigation")
        if FileManager.default.fileExists(atPath: root.path) {
            try FileManager.default.removeItem(at: root)
        }
        let set = FirmwareCatalog.local.latestSupported
        let source = try await CachedRRGSourceAcquirer.applicationSupport.acquire(.supported,
                                                                                   into: root.appending(path: "source"))
        let manifest = try await LocalPM5CompatibilityPreparer().prepareClient(
            source: source, set: set, into: root.appending(path: "client"))
        #expect(manifest.sourceChecksum.count == 9)
        let service = FirmwareComponentPreparationService(
            acquirer: CachedRRGSourceAcquirer.applicationSupport,
            builder: LocalPM5CompatibilityPreparer(),
            clientStore: PreparedFirmwareClientStore(root: root.appending(path: "clients"), approvedSources: [.supported]),
            runtimeStore: FirmwareRuntimeStore(root: root.appending(path: "runtimes")),
            verifier: LocalFirmwareClientVerifier())
        let client = try await service.prepareClient(set: set, source: .supported,
                                                     workspace: root.appending(path: "work"))
        try client.verify(set: set, approvedSources: [.supported])
        #expect(client.manifest.version == "v4.23346")
        #expect(client.manifest.source.revision == FirmwareSourceIdentity.supported.revision)
        #expect(client.manifest.buildOutput.contains("Client: Iceman/HEAD/v4.23346 "))
        #expect(!FileManager.default.fileExists(atPath: service.runtimeStore.root.path))
        try FileManager.default.removeItem(at: root)
    }

    @Test func prepareOfficialTargetOnHost() async throws {
        guard FileManager.default.fileExists(atPath: "/tmp/ProxCommand-M9-real-local-preparation") else { return }
        let set = FirmwareCatalog.local.latestSupported
        let service = FirmwarePreparationService(
            acquirer: CachedRRGSourceAcquirer.applicationSupport,
            preparer: LocalPM5CompatibilityPreparer(),
            store: FirmwareRuntimeStore.applicationSupport,
            clientVerifier: LocalFirmwareClientVerifier()
        )
        let workspace = FileManager.default.temporaryDirectory.appending(path: "ProxCommand-M9-" + UUID().uuidString)
        let runtime = try await service.prepareRuntime(set: set, workspace: workspace)
        try runtime.manifest.verify(in: runtime.directory, set: set)
        #expect(runtime.manifest.toolchainVersion == "13.3.Rel1")
        #expect(runtime.manifest.clientBuildOutput?.contains("v4.23346") == true)
        #expect(Set(runtime.manifest.components.map(\.component)) == Set(FirmwareComponent.allCases))
    }
}
