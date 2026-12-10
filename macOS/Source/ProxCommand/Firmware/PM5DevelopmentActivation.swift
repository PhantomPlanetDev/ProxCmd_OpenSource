import Foundation

struct PM5DevelopmentActivation: Codable, Equatable {
    let source: FirmwareSourceIdentity
    let description: String
    let activatedAt: Date
    var bwmHostBuild: Bool? = nil

    var candidate: PM5DevelopmentCandidate? {
        try? PM5DevelopmentCandidate(source: source, description: description, bwmHostBuild: bwmHostBuild ?? false)
    }
}

struct PM5DevelopmentActivationStore {
    let file: URL

    static var applicationSupport: Self {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return Self(file: base.appending(path: "ProxCmdCommunity/Device Runtimes/Proxmark5/development-activation.json"))
    }

    func save(_ candidate: PM5DevelopmentCandidate, at date: Date = Date()) throws {
        try candidate.validate()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let activation = PM5DevelopmentActivation(source: candidate.source,
                                                  description: candidate.description, activatedAt: date, bwmHostBuild: candidate.bwmHostBuild)
        try JSONEncoder().encode(activation).write(to: file, options: .atomic)
    }

    func verifiedRuntime() -> InstalledFirmwareRuntime? {
        guard let data = try? Data(contentsOf: file),
              let activation = try? JSONDecoder().decode(PM5DevelopmentActivation.self, from: data),
              let candidate = activation.candidate,
              let runtime = try? FirmwareRuntimeStore.applicationSupport.retained(set: candidate.set),
              (try? LocalFirmwareClientVerifier().verify(runtime, set: candidate.set)) != nil else {
            return nil
        }
        return runtime
    }

    func activeCommit(for executable: URL) -> String? {
        guard let runtime = verifiedRuntime(),
              runtime.clientURL.standardizedFileURL == executable.standardizedFileURL else { return nil }
        return runtime.manifest.source.revision
    }
}
