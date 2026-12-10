import Foundation

struct InstalledIcemanVersion: Equatable {
    let completeVersion: String?
    let normalizedRelease: IcemanReleaseVersion?

    init(_ completeVersion: String?) {
        self.completeVersion = completeVersion
        normalizedRelease = completeVersion.flatMap(IcemanReleaseVersion.normalize)
    }

    var displayValue: String { completeVersion ?? "Unable to determine" }
}

enum PM5FirmwareChannel: String, Equatable {
    case release = "Release"
    case development = "Development"
    case unknown = "Unknown"
}

enum PM5RuntimeCompatibility: String, Equatable {
    case communicating = "Reader communicating"
    case unverified = "Not verified"
}

struct PM5InstalledFirmwareIdentity: Equatable {
    let reportedVersion: String?
    let normalizedVersion: IcemanReleaseVersion?
    let channel: PM5FirmwareChannel
    let exactSourceCommit: String?
    let featureVersion: Int?
    let rawBuildString: String?

    init(profile: DeviceProfile?) {
        let firmware = profile?.hardware.isProxmark5 == true ? profile?.firmware : nil
        let reported = firmware?.version == "Unknown" ? nil : firmware?.version
        reportedVersion = reported
        normalizedVersion = reported.flatMap { IcemanReleaseVersion.normalize($0) }
        rawBuildString = firmware?.rawBuildString
        exactSourceCommit = nil
        featureVersion = nil
        if let reported, reported == FirmwareCatalog.local.historicalRestoreBaseline.release.version.description {
            channel = .release
        } else if let reported, reported.range(of: #"^(?:v[0-9]+\.[0-9]+-[0-9]+-g[0-9A-Fa-f]+(?:-suspect|-unclean)?|[0-9A-Fa-f]{7,40}(?:-suspect|-unclean)?|v[0-9]+\.[0-9]+-(?:suspect|unclean))$"#, options: .regularExpression) != nil {
            channel = .development
        } else {
            channel = .unknown
        }
    }

    var displayVersion: String {
        guard let reportedVersion else { return "Unknown" }
        if channel == .release {
            return FirmwareIdentityPresentation(raw: reportedVersion).displayName
        }
        return FirmwareIdentityPresentation(raw: reportedVersion).displayName
    }
}

