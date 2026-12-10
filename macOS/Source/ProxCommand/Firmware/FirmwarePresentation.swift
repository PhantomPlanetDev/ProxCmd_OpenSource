import Foundation

enum FirmwareComponentKind: String, CaseIterable {
    case fullimage = "Fullimage"
    case fpga = "FPGA"
    case bwm = "BWM"
    case bootrom = "Bootrom"

    var displayName: String { self == .fullimage ? "MAIN FIRMWARE" : rawValue.uppercased() }
}

struct FirmwareComponentChoice: Equatable {
    let kind: FirmwareComponentKind
    let isIncluded: Bool
    let updateVersion: String?
}

struct FirmwareInstallPresentation: Equatable {
    let components: [FirmwareComponentChoice]

    static func standard(target: FirmwareCompatibilitySet) -> Self {
        Self(components: [
            FirmwareComponentChoice(kind: .fullimage, isIncluded: true, updateVersion: FirmwareVersionLabel.release(target.release))
        ])
    }
}

struct FirmwareClientStatus: Equatable {
    let version: String
    let message: String
    let executable: URL?
    let validatedForInstall: Bool

    static func bundled(version: String? = BundledClientVersion.current,
                        executable: URL? = ClientLocation.bundledURL,
                        supported: FirmwareCompatibilitySet = FirmwareCatalog.local.latestSupported) -> Self {
        let exists = executable.map { FileManager.default.isExecutableFile(atPath: $0.path) } ?? false
        let parsed = version.flatMap { IcemanReleaseVersion.normalize($0) }
        let display = parsed?.description ?? "Unknown"
        let message = !exists || parsed == nil ? "Client update required · identity unavailable" :
            parsed! < supported.requiredClientVersion ? "Client update required" :
            "Client update required · not verified for this firmware"
        return Self(version: display, message: message, executable: executable,
                    validatedForInstall: false)
    }

    static func prepared(_ runtime: ActivatedFirmwareRuntime?, set: FirmwareCompatibilitySet) -> Self? {
        guard let runtime else { return nil }
        let executable = runtime.runtime.clientURL
        let valid = (try? runtime.verify(set: set)) != nil &&
            FileManager.default.isExecutableFile(atPath: executable.path) &&
            runtime.runtime.manifest.clientVersion == set.requiredClientVersion.description &&
            runtime.runtime.manifest.source.revision.hasPrefix(set.release.upstreamRevision)
        return Self(version: FirmwareVersionLabel.release(set.release),
                    message: valid ?
                        "Client ready" :
                        "Client update required · validation failed",
                    executable: executable, validatedForInstall: valid)
    }

    static func preparedClient(_ client: PreparedFirmwareClient?, set: FirmwareCompatibilitySet) -> Self? {
        guard let client else { return nil }
        let valid = (try? client.verifyStoredIdentity(set: set,
            approvedSources: FirmwareRestoreCatalog.production.approvedSources)) != nil
        return Self(version: FirmwareVersionLabel.release(set.release),
                    message: valid ?
                        "Client ready" :
                        "Client verification failed",
                    executable: client.executable, validatedForInstall: valid)
    }
}

enum FirmwareReleaseDate {
    static func display(_ value: String) -> String {
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, parts[1] >= 1, parts[1] <= 12,
              parts[2] >= 1, parts[2] <= 31 else { return value }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return value }
        let checked = calendar.dateComponents([.year, .month, .day], from: date)
        guard checked.year == parts[0], checked.month == parts[1], checked.day == parts[2] else { return value }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d, yyyy"
        return formatter.string(from: date)
    }
}

enum FirmwareVersionLabel {
    nonisolated static func release(_ release: SupportedFirmwareRelease) -> String {
        release.version.description + " (" + release.nickname + ")"
    }

    static func installed(_ raw: String?, supported: SupportedFirmwareRelease) -> String {
        guard let raw, let version = IcemanReleaseVersion.normalize(raw) else { return "Unknown" }
        if version == supported.version && raw == version.description { return release(supported) }
        return version.description + " (Development Build)"
    }
}

enum FirmwarePrimaryAction: Equatable {
    case download
    case install

    var title: String { self == .download ? "Download" : "Install" }
}

@MainActor
struct FirmwareOverview: Equatable {
    let installed: String
    let latestSupported: String
    let primaryAction: FirmwarePrimaryAction
    let updateAvailable: Bool
    let status: String

    init(installedRaw: String?, supported: SupportedFirmwareRelease, downloaded: Bool) {
        installed = FirmwareVersionLabel.installed(installedRaw, supported: supported)
        latestSupported = FirmwareVersionLabel.release(supported)
        primaryAction = downloaded ? .install : .download
        updateAvailable = installedRaw.flatMap(IcemanReleaseVersion.normalize).map { $0 < supported.version } ?? false
        if installedRaw == nil {
            status = "Connect a Proxmark5"
        } else if let version = installedRaw.flatMap(IcemanReleaseVersion.normalize) {
            if version < supported.version {
                status = downloaded ? "Downloaded · ready to install" : "Update available"
            } else if version == supported.version && installedRaw == version.description {
                status = "Latest Supported installed"
            } else if version == supported.version {
                status = "Development build installed"
            } else {
                status = "Newer firmware installed"
            }
        } else {
            status = "Unable to determine installed version"
        }
    }
}
