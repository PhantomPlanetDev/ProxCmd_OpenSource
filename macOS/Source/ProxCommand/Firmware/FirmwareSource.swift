import Foundation

nonisolated struct FirmwareSourceIdentity: Equatable, Codable, Sendable {
    let repository: String
    let tag: String
    let revision: String
    let platform: String

    static let supported = Self(
        repository: "https://github.com/RfidResearchGroup/proxmark3",
        tag: "v4.23346",
        revision: "dc0110c29d320e04b37ea436ee2924901407ae72",
        platform: "PM5"
    )

    static var supportedBWMIdentifier: String { "pm5-iceman-" + supported.tag + "-bwm" }

    var archiveURL: URL {
        URL(string: repository + "/archive/" + revision + ".zip")!
    }

    func validate(against set: FirmwareCompatibilitySet, approvedSources: [Self] = [.supported]) throws {
        let development = set.developmentDescription.flatMap(RRGGitDescription.parse)
        let pinnedDevelopment = (development?.distance ?? 0) > 0 && development?.dirty == false &&
            development?.release == set.release.version &&
            development?.abbreviatedCommit.map { revision.lowercased().hasPrefix($0) } == true &&
            set.identifier == "pm5-development-" + revision.lowercased() + (set.bwmHostBuild ? "-bwm" : "")
        let pinnedBWMRelease = self == .supported && set.bwmHostBuild && set.developmentDescription == nil &&
            set.identifier == Self.supportedBWMIdentifier
        guard (!set.bwmHostBuild || pinnedDevelopment || pinnedBWMRelease), approvedSources.contains(self) || pinnedDevelopment else {
            throw FirmwarePreparationError.unsupportedSource
        }
        guard
              repository == Self.supported.repository,
              revision.count == 40,
              revision.allSatisfy(\.isHexDigit),
              revision.hasPrefix(set.release.upstreamRevision),
              platform == "PM5",
              set.release.version.description == tag,
              set.release.targetHardware == .proxmark5 else {
            throw FirmwarePreparationError.unsupportedSource
        }
    }
}

nonisolated enum FirmwarePreparationError: Error, Equatable, LocalizedError {
    case unsupportedSource
    case incompleteSource
    case sourceUnavailable
    case toolchainUnavailable
    case buildFailed
    case missingComponent
    case integrityMismatch
    case runtimeInstallFailed
    case runtimeActivationFailed
    case runtimeInUse
    case clientVerificationFailed
    case unsupportedArchitecture
    case toolchainIntegrityFailed
    case sourceRevisionMismatch
    case invalidFullimage
    case buildDiagnostic(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedSource: "Source does not match the supported RRG revision."
        case .incompleteSource: "The source archive is incomplete."
        case .sourceUnavailable: "The official RRG source could not be retrieved."
        case .toolchainUnavailable: "The PM5 build tools are unavailable. Retry preparation."
        case .buildFailed: "The PM5 firmware build did not complete. Check the build tools and source, then retry."
        case .missingComponent: "A required firmware or client file is missing. Prepare the download again."
        case .integrityMismatch: "A prepared component failed its local integrity check."
        case .runtimeInstallFailed: "The prepared firmware files could not be saved on this Mac."
        case .runtimeActivationFailed: "The matching client could not be selected. Prepare it again."
        case .runtimeInUse: "This download is in use. Finish or cancel the firmware operation before deleting it."
        case .clientVerificationFailed: "The matching Iceman client could not be verified."
        case .unsupportedArchitecture: "This Mac architecture has no approved ARM toolchain."
        case .toolchainIntegrityFailed: "The ARM toolchain failed integrity or version verification."
        case .sourceRevisionMismatch: "The source does not match the approved release revision."
        case .invalidFullimage: "The prepared Fullimage is not a verified PM5 ARM image."
        case .buildDiagnostic(let detail): "Managed build failed: " + detail
        }
    }
}

struct RetrievedFirmwareSource {
    let identity: FirmwareSourceIdentity
    let directory: URL
}

protocol FirmwareSourceAcquiring {
    func acquire(_ identity: FirmwareSourceIdentity, into directory: URL) async throws -> RetrievedFirmwareSource
}

struct OfficialRRGSourceAcquirer: FirmwareSourceAcquiring {
    var approvedSources: [FirmwareSourceIdentity] = [.supported]

    func acquire(_ identity: FirmwareSourceIdentity, into directory: URL) async throws -> RetrievedFirmwareSource {
        guard approvedSources.contains(identity) else {
            throw FirmwarePreparationError.unsupportedSource
        }
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let archive = directory.appending(path: "source.zip")
        let extracted = directory.appending(path: "source")
        do {
            let (download, response) = try await URLSession.shared.download(from: identity.archiveURL)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw FirmwarePreparationError.sourceUnavailable }
            try manager.moveItem(at: download, to: archive)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = ["-x", "-k", archive.path, extracted.path]
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0,
                  let source = try manager.contentsOfDirectory(at: extracted, includingPropertiesForKeys: nil).first,
                  try manager.contentsOfDirectory(at: extracted, includingPropertiesForKeys: nil).count == 1,
                  source.lastPathComponent == "proxmark3-" + identity.revision,
                  manager.fileExists(atPath: source.appending(path: "Makefile").path),
                  manager.fileExists(atPath: source.appending(path: "Makefile.platform.sample").path),
                  manager.fileExists(atPath: source.appending(path: "client").path),
                  manager.fileExists(atPath: source.appending(path: "armsrc").path) else {
                throw FirmwarePreparationError.incompleteSource
            }
            return RetrievedFirmwareSource(identity: identity, directory: source)
        } catch let error as FirmwarePreparationError {
            throw error
        } catch {
            throw FirmwarePreparationError.sourceUnavailable
        }
    }
}
