import Foundation

struct CachedRRGSourceAcquirer: FirmwareSourceAcquiring {
    let root: URL
    var approvedSources: [FirmwareSourceIdentity] = [.supported]

    nonisolated static var applicationSupport: Self {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return Self(root: base.appending(path: "ProxCmdCommunity/Source Cache/RRG"))
    }

    func acquire(_ identity: FirmwareSourceIdentity, into directory: URL) async throws -> RetrievedFirmwareSource {
        guard identity.repository == FirmwareSourceIdentity.supported.repository else {
            throw FirmwarePreparationError.unsupportedSource
        }
        let manager = FileManager.default
        let cached = root.appending(path: identity.tag).appending(path: identity.revision)
        let metadata = cached.appending(path: "source-identity.json")
        if !approvedSources.contains(identity) {
            try PM5DevelopmentDiscovery.verifyCache(at: cached, source: identity)
        }
        if !manager.fileExists(atPath: metadata.path) || !manager.fileExists(atPath: cached.appending(path: ".git").path) {
            guard approvedSources.contains(identity) else { throw FirmwarePreparationError.unsupportedSource }
            let staging = root.appending(path: ".staging-" + UUID().uuidString)
            try manager.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? manager.removeItem(at: staging) }
            let complete = staging.appending(path: "complete")
            try FirmwareBuildProcess.run("/usr/bin/git", ["clone", "--depth", "1", "--branch", identity.tag, identity.repository, complete.path], in: staging)
            guard try FirmwareBuildProcess.output("/usr/bin/git", ["rev-parse", "HEAD"], in: complete).trimmingCharacters(in: .whitespacesAndNewlines) == identity.revision else {
                throw FirmwarePreparationError.sourceRevisionMismatch
            }
            try JSONEncoder().encode(identity).write(to: complete.appending(path: "source-identity.json"), options: .atomic)
            try manager.createDirectory(at: cached.deletingLastPathComponent(), withIntermediateDirectories: true)
            if manager.fileExists(atPath: cached.path) { try manager.removeItem(at: cached) }
            try manager.moveItem(at: complete, to: cached)
        }
        let recorded = try JSONDecoder().decode(FirmwareSourceIdentity.self, from: Data(contentsOf: metadata))
        guard recorded == identity,
              manager.fileExists(atPath: cached.appending(path: "Makefile").path),
              manager.fileExists(atPath: cached.appending(path: "armsrc").path) else {
            throw FirmwarePreparationError.sourceRevisionMismatch
        }
        guard try FirmwareBuildProcess.output("/usr/bin/git", ["rev-parse", "HEAD"], in: cached).trimmingCharacters(in: .whitespacesAndNewlines) == identity.revision else {
            throw FirmwarePreparationError.sourceRevisionMismatch
        }
        let working = directory.appending(path: "source")
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        try manager.copyItem(at: cached, to: working)
        return RetrievedFirmwareSource(identity: identity, directory: working)
    }
}
