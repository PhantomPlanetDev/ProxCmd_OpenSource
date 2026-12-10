import Foundation

struct ReaderClientBinding: Codable, Equatable {
    let family: PhysicalDeviceFamily
    let deviceID: String
    let usbSerial: String?
    let firmwareVersion: String
    let source: FirmwareSourceIdentity
    let description: String
    let bwm: Bool
}

struct ReaderClientRegistry {
    let file: URL
    let clients: PreparedFirmwareClientStore
    var sourceCacheRoot: URL? = CachedRRGSourceAcquirer.applicationSupport.root

    static var applicationSupport: Self {
        Self(file: FirmwareRuntimeStore.applicationSupport.root.appending(path: "reader-client-bindings.json"),
             clients: .applicationSupport)
    }

    func bindings() -> [ReaderClientBinding] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([ReaderClientBinding].self, from: data)) ?? []
    }

    func preparedClients() -> [PreparedFirmwareClient] {
        let directories = (try? FileManager.default.contentsOfDirectory(at: clients.root,
            includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return directories.sorted {
            let left = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let right = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return left > right
        }.compactMap { directory in
            guard let data = try? Data(contentsOf: directory.appending(path: "client-manifest.json")),
                  var manifest = try? JSONDecoder().decode(PreparedFirmwareClientManifest.self, from: data),
                  manifest.trackedSourceClean == true,
                  let candidate = Self.candidate(manifest) else { return nil }
            if manifest.capabilitiesVersion == nil, let sourceCacheRoot {
                let sourceDirectory = sourceCacheRoot.appending(path: manifest.source.tag).appending(path: manifest.source.revision)
                if (try? PM5DevelopmentDiscovery.verifyCache(at: sourceDirectory, source: manifest.source)) != nil {
                    manifest.capabilitiesVersion = PM5SourceBuildMetadata.read(at: sourceDirectory).capabilitiesVersion
                }
            }
            let client = PreparedFirmwareClient(directory: directory, manifest: manifest)
            guard (try? client.verify(set: candidate.set, approvedSources: [candidate.source])) != nil else { return nil }
            return client
        }
    }

    static func candidate(_ manifest: PreparedFirmwareClientManifest) -> PM5DevelopmentCandidate? {
        guard let description = manifest.buildOutput.range(of: #"v\d+\.\d+-\d+-g[0-9a-fA-F]+"#,
            options: .regularExpression).map({ String(manifest.buildOutput[$0]) }) else { return nil }
        return try? PM5DevelopmentCandidate(source: manifest.source, description: description,
                                           bwmHostBuild: manifest.bwmHostBuild ?? false)
    }

    static func matches(_ profile: DeviceProfile, client: PreparedFirmwareClient) -> Bool {
        guard profile.hardware.isProxmark5, let candidate = candidate(client.manifest) else { return false }
        let version = profile.firmware.version
        if candidate.matchesReportedBuild(version) { return true }
        guard client.manifest.trackedSourceClean == true, version.hasSuffix("-suspect"),
              candidate.matchesReportedBuild(String(version.dropLast("-suspect".count))),
              let build = profile.firmware.rawBuildString else { return false }
        let checksum = build.split(whereSeparator: \.isWhitespace).last.map(String.init)
        return checksum?.lowercased() == client.manifest.sourceChecksum.lowercased()
    }

    func boundClient(serial: String?) -> PreparedFirmwareClient? {
        guard let serial, let binding = bindings().first(where: { $0.usbSerial == serial && $0.family == .proxmark5 }) else { return nil }
        return preparedClients().first { client in
            client.manifest.source == binding.source &&
            Self.candidate(client.manifest)?.matchesReportedBuild(binding.firmwareVersion.hasSuffix("-suspect") ? String(binding.firmwareVersion.dropLast("-suspect".count)) : binding.firmwareVersion) == true &&
            (client.manifest.bwmHostBuild ?? false) == binding.bwm
        }
    }

    func record(profile: DeviceProfile, serial: String?, executable: URL) throws {
        guard profile.hardware.isProxmark5, let uid = profile.hardware.uniqueIdentifier,
              let client = preparedClients().first(where: { $0.executable.resolvingSymlinksInPath() == executable.resolvingSymlinksInPath() }),
              let candidate = Self.candidate(client.manifest),
              Self.matches(profile, client: client) else { return }
        let binding = ReaderClientBinding(family: .proxmark5, deviceID: uid, usbSerial: serial,
            firmwareVersion: profile.firmware.version, source: candidate.source,
            description: candidate.description, bwm: candidate.bwmHostBuild)
        var records = bindings().filter { $0.deviceID != uid }
        records.append(binding)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(records).write(to: file, options: .atomic)
    }
}

struct ConnectionFailureEvidence: Identifiable {
    let id = UUID()
    let message: String
    let executable: String?
    let executableHash: String?
    let endpoint: String?
    let rawOutput: String
}
