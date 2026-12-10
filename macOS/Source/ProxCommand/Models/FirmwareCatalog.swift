struct FirmwareCatalog: Equatable {
    let latestSupported: FirmwareCompatibilitySet
    let latestUpstream: SupportedFirmwareRelease?
    let capabilities: [FirmwareCapabilityStatus]
    let approvedUpdate: ApprovedPM5Firmware?

    var historicalRestoreBaseline: FirmwareCompatibilitySet { latestSupported }

    init(latestSupported: FirmwareCompatibilitySet, latestUpstream: SupportedFirmwareRelease?,
         capabilities: [FirmwareCapabilityStatus], approvedUpdate: ApprovedPM5Firmware? = nil) {
        self.latestSupported = latestSupported
        self.latestUpstream = latestUpstream
        self.capabilities = capabilities
        self.approvedUpdate = approvedUpdate.flatMap { (try? $0.validate()) != nil ? $0 : nil }
    }

    static let local: Self = {
        let version = IcemanReleaseVersion(major: 4, release: 23346)
        let release = SupportedFirmwareRelease(
            version: version,
            nickname: "Frosty Lemon",
            releaseDate: "2026-09-18",
            upstreamRevision: "dc0110c",
            targetHardware: .proxmark5
        )
        return Self(
            latestSupported: FirmwareCompatibilitySet(
                identifier: "pm5-iceman-v4.23346",
                release: release,
                requiredClientVersion: version,
                requiredDeviceFirmwareVersion: version,
                package: nil
            ),
            latestUpstream: nil,
            capabilities: [
                FirmwareCapabilityStatus(
                    name: "Battery Wireless Module",
                    upstream: .experimental,
                    proxCommand: .unsupported,
                    ble: .unavailable,
                    wifi: .unavailable
                )
            ],
            approvedUpdate: nil
        )
    }()
}
