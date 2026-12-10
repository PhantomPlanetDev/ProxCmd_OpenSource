import Foundation

protocol FirmwareComponentBuilding {
    func prepareClient(source: RetrievedFirmwareSource, set: FirmwareCompatibilitySet,
                       into directory: URL) async throws -> PreparedFirmwareClientManifest
    func prepareFirmware(source: RetrievedFirmwareSource, set: FirmwareCompatibilitySet,
                         client: PreparedFirmwareClient, into directory: URL) async throws -> LocalFirmwareManifest
}

extension LocalPM5CompatibilityPreparer: FirmwareComponentBuilding { }

struct FirmwareComponentPreparationService {
    let acquirer: any FirmwareSourceAcquiring
    let builder: any FirmwareComponentBuilding
    let clientStore: PreparedFirmwareClientStore
    let runtimeStore: FirmwareRuntimeStore
    let verifier: any FirmwareClientVerifying

    func prepareClient(set: FirmwareCompatibilitySet, source: FirmwareSourceIdentity,
                       workspace: URL) async throws -> PreparedFirmwareClient {
        try source.validate(against: set, approvedSources: clientStore.approvedSources)
        if let retained = try clientStore.retained(set: set) {
            guard retained.manifest.source == source else { throw FirmwarePreparationError.sourceRevisionMismatch }
            return retained
        }
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }
        let retrieved = try await acquirer.acquire(source, into: workspace.appending(path: "download"))
        let staged = workspace.appending(path: "client")
        let manifest = try await builder.prepareClient(source: retrieved, set: set, into: staged)
        return try clientStore.install(staged: staged, manifest: manifest, set: set)
    }

    func prepareFirmware(set: FirmwareCompatibilitySet, source: FirmwareSourceIdentity,
                         client: PreparedFirmwareClient, workspace: URL) async throws -> ActivatedFirmwareRuntime {
        try client.verify(set: set, approvedSources: clientStore.approvedSources)
        guard client.manifest.source == source else { throw FirmwarePreparationError.sourceRevisionMismatch }
        if let retained = try runtimeStore.retained(set: set) {
            guard retained.manifest.source == source,
                  retained.manifest.components.first(where: { $0.component == .client })?.sha256 == client.manifest.executableHash else {
                throw FirmwarePreparationError.clientVerificationFailed
            }
            return try FirmwareRuntimeActivator(store: runtimeStore, verifier: verifier).activate(retained, set: set)
        }
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }
        let retrieved = try await acquirer.acquire(source, into: workspace.appending(path: "download"))
        let staged = workspace.appending(path: "firmware")
        let manifest = try await builder.prepareFirmware(source: retrieved, set: set, client: client, into: staged)
        let runtime = try runtimeStore.install(staged: staged, manifest: manifest, set: set)
        return try FirmwareRuntimeActivator(store: runtimeStore, verifier: verifier).activate(runtime, set: set)
    }
}
