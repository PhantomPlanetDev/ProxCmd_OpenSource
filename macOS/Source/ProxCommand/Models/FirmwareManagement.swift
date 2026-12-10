import Foundation

nonisolated enum FirmwareTargetHardware: String, Equatable, Sendable {
    case proxmark5 = "Proxmark5"
}

nonisolated struct SupportedFirmwareRelease: Equatable, Sendable {
    let version: IcemanReleaseVersion
    let nickname: String
    let releaseDate: String
    let upstreamRevision: String
    let targetHardware: FirmwareTargetHardware

    var displayName: String { version.description + " " + nickname }
}

nonisolated struct FirmwareChecksum: Equatable, Sendable {
    enum Algorithm: String, Sendable {
        case sha256 = "SHA-256"
    }

    let algorithm: Algorithm
    let value: String
}

nonisolated struct FirmwarePackageMetadata: Equatable, Sendable {
    let packageIdentifier: String
    let checksum: FirmwareChecksum?
    let targetHardware: FirmwareTargetHardware
    let compatibleClientVersion: IcemanReleaseVersion
    let compatibleDeviceFirmwareVersion: IcemanReleaseVersion
    let requiredProxCommandVersion: String
}

nonisolated struct FirmwareCompatibilitySet: Equatable, Sendable {
    let identifier: String
    let release: SupportedFirmwareRelease
    let requiredClientVersion: IcemanReleaseVersion
    let requiredDeviceFirmwareVersion: IcemanReleaseVersion
    let package: FirmwarePackageMetadata?
    var developmentDescription: String? = nil
    var bwmHostBuild = false
    var storageIdentifier: String { developmentDescription == nil && !bwmHostBuild ? release.version.description : identifier }
}

enum FirmwareManagementEligibility: Equatable {
    case eligible
    case noConnectedDevice
    case unsupportedHardware
}

enum UpstreamCapabilityStatus: String, Equatable {
    case unsupported = "Unsupported"
    case experimental = "Experimental"
    case supported = "Supported"
}

enum ProxCommandCapabilityStatus: String, Equatable {
    case unsupported = "Not Supported"
    case notValidated = "Not Yet Validated"
    case supported = "Supported"
}

enum ManagedTransportAvailability: String, Equatable {
    case unavailable = "Unavailable"
    case available = "Available"
}

struct FirmwareCapabilityStatus: Equatable {
    let name: String
    let upstream: UpstreamCapabilityStatus
    let proxCommand: ProxCommandCapabilityStatus
    let ble: ManagedTransportAvailability
    let wifi: ManagedTransportAvailability
}

struct FirmwareManagerSnapshot: Equatable {
    let application: InstalledApplicationVersion
    let client: InstalledIcemanVersion
    let installedFirmware: PM5InstalledFirmwareIdentity
    let eligibility: FirmwareManagementEligibility
    let runtimeCompatibility: PM5RuntimeCompatibility
    let approvedUpdate: ApprovedPM5Firmware?
    let latestUpstream: SupportedFirmwareRelease?
    let capabilities: [FirmwareCapabilityStatus]

    static func evaluate(
        profile: DeviceProfile?,
        application: InstalledApplicationVersion = .current,
        bundledClientVersion: String? = BundledClientVersion.current,
        catalog: FirmwareCatalog = .local
    ) -> Self {
        let client = InstalledIcemanVersion(profile?.firmware.clientVersion ?? bundledClientVersion)
        let eligibility: FirmwareManagementEligibility
        if let profile {
            eligibility = profile.isFirmwareManagementEligible ? .eligible : .unsupportedHardware
        } else {
            eligibility = .noConnectedDevice
        }
        return Self(
            application: application,
            client: client,
            installedFirmware: PM5InstalledFirmwareIdentity(profile: profile),
            eligibility: eligibility,
            runtimeCompatibility: profile?.connection.state == .connected && profile?.hardware.isProxmark5 == true ?
                .communicating : .unverified,
            approvedUpdate: catalog.approvedUpdate,
            latestUpstream: catalog.latestUpstream,
            capabilities: catalog.capabilities
        )
    }
}

enum BundledClientVersion {
    static var current: String? {
        guard let executable = ClientLocation.bundledURL else { return nil }
        let bundleURL = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard let bundle = Bundle(url: bundleURL),
              let short = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return nil }
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        return "v" + short + (build.map { "-" + $0 } ?? "")
    }
}
