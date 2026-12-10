import Foundation

struct FirmwarePreparationService {
    let acquirer: any FirmwareSourceAcquiring
    let preparer: any FirmwareCompatibilityPreparing
    let store: FirmwareRuntimeStore
    let clientVerifier: any FirmwareClientVerifying

    func prepareLatestSupported(workspace: URL, progress: ((String) -> Void)? = nil) async throws -> ActivatedFirmwareRuntime {
        guard let approved = FirmwareCatalog.local.approvedUpdate else {
            throw FirmwarePreparationError.unsupportedSource
        }
        let set = approved.set
        progress?("Checking prepared compatibility set")
        if let retained = try store.retained(set: set) {
            progress?("Verifying matching Iceman client")
            return try FirmwareRuntimeActivator(store: store, verifier: clientVerifier).activate(retained, set: set)
        }
        return try await prepare(set: set, source: approved.source, workspace: workspace, progress: progress)
    }

    func prepare(set: FirmwareCompatibilitySet, workspace: URL, progress: ((String) -> Void)? = nil) async throws -> ActivatedFirmwareRuntime {
        let runtime = try await prepareRuntime(set: set, workspace: workspace, progress: progress)
        progress?("Activating matching Iceman client")
        return try FirmwareRuntimeActivator(store: store, verifier: clientVerifier).activate(runtime, set: set)
    }

    func prepare(set: FirmwareCompatibilitySet, source: FirmwareSourceIdentity, workspace: URL, progress: ((String) -> Void)? = nil) async throws -> ActivatedFirmwareRuntime {
        try source.validate(against: set, approvedSources: store.approvedSources)
        if let retained = try store.retained(set: set) {
            guard retained.manifest.source == source else { throw FirmwarePreparationError.sourceRevisionMismatch }
            return try FirmwareRuntimeActivator(store: store, verifier: clientVerifier).activate(retained, set: set)
        }
        let runtime = try await prepareRuntime(set: set, source: source, workspace: workspace, progress: progress)
        progress?("Activating matching Iceman client")
        return try FirmwareRuntimeActivator(store: store, verifier: clientVerifier).activate(runtime, set: set)
    }

    func prepareRuntime(set: FirmwareCompatibilitySet, workspace: URL, progress: ((String) -> Void)? = nil) async throws -> InstalledFirmwareRuntime {
        try await prepareRuntime(set: set, source: try sourceIdentity(for: set), workspace: workspace, progress: progress)
    }

    func prepareRuntime(set: FirmwareCompatibilitySet, source identity: FirmwareSourceIdentity, workspace: URL, progress: ((String) -> Void)? = nil) async throws -> InstalledFirmwareRuntime {
        try identity.validate(against: set, approvedSources: store.approvedSources)
        let manager = FileManager.default
        try manager.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: workspace) }
        progress?("Downloading official RRG source")
        let source = try await acquirer.acquire(identity, into: workspace.appending(path: "download"))
        try source.identity.validate(against: set, approvedSources: store.approvedSources)
        let stagedRuntime = workspace.appending(path: "runtime")
        try manager.createDirectory(at: stagedRuntime, withIntermediateDirectories: true)
        progress?("Building PM5 firmware and matching client")
        let manifest = try await preparer.prepare(source: source, set: set, into: stagedRuntime)
        progress?("Verifying compatibility set")
        try manifest.verify(in: stagedRuntime, set: set, approvedSources: store.approvedSources)
        try clientVerifier.verify(InstalledFirmwareRuntime(directory: stagedRuntime, manifest: manifest), set: set)
        return try store.install(staged: stagedRuntime, manifest: manifest, set: set)
    }

    private func sourceIdentity(for set: FirmwareCompatibilitySet) throws -> FirmwareSourceIdentity {
        if set == FirmwareCatalog.local.latestSupported { return .supported }
        throw FirmwarePreparationError.unsupportedSource
    }
}
