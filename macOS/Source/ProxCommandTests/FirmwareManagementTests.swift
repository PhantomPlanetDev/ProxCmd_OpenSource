import Testing
@testable import ProxCommand

@MainActor
struct FirmwareManagementTests {
    @Test func identifiedPM5CommunicatesWithoutAnApprovedUpdate() {
        let snapshot = FirmwareManagerSnapshot.evaluate(profile: profile())
        #expect(snapshot.eligibility == .eligible)
        #expect(snapshot.runtimeCompatibility == .communicating)
        #expect(snapshot.installedFirmware.channel == .development)
        #expect(snapshot.approvedUpdate == nil)
    }

    @Test func genericHardwareCannotUsePM5FirmwareManager() {
        let snapshot = FirmwareManagerSnapshot.evaluate(profile: profile(isPM5: false))
        #expect(snapshot.eligibility == .unsupportedHardware)
        #expect(snapshot.runtimeCompatibility == .unverified)
        #expect(snapshot.approvedUpdate == nil)
    }

    @Test func recognizesReportedReleaseDevelopmentAndUnknownSeparately() {
        let release = PM5InstalledFirmwareIdentity(profile: profile(device: "v4.23346"))
        #expect(release.channel == .release)
        #expect(release.displayVersion == "Frosty Lemon · v4.23346")
        let development = PM5InstalledFirmwareIdentity(profile: profile(device: "v4.23346-17-gabcdef012-suspect"))
        #expect(development.channel == .development)
        #expect(development.displayVersion == "v4.23346 (Development Build)")
        #expect(FirmwareIdentityPresentation(raw: development.reportedVersion!).revision == "gabcdef012")
        #expect(development.reportedVersion == "v4.23346-17-gabcdef012-suspect")
        let commit = PM5InstalledFirmwareIdentity(profile: profile(device: "e6d7cd1f9-suspect"))
        #expect(commit.channel == .development)
        let unknown = PM5InstalledFirmwareIdentity(profile: profile(device: "experimental-user-build"))
        #expect(unknown.channel == .unknown)
        #expect(unknown.displayVersion == "experimental-user-build")
        #expect(unknown.exactSourceCommit == nil)
        #expect(unknown.featureVersion == nil)
    }

    @Test func versionNormalizationDoesNotClaimAnExactCommit() {
        #expect(IcemanReleaseVersion.normalize("v4.23346") == version(23346))
        #expect(IcemanReleaseVersion.normalize("v4.21611-1714-gf76ae2b3f-suspect") == version(21611))
        #expect(IcemanReleaseVersion.normalize("Iceman/master/v4.21611-1714-gf76ae2b3f-suspect") == version(21611))
        #expect(IcemanReleaseVersion.normalize("Iceman v4.21611") == nil)
        #expect(PM5InstalledFirmwareIdentity(profile: profile()).exactSourceCommit == nil)
    }

    @Test func upstreamDiscoveryDoesNotGrantUpdateApproval() {
        let upstream = SupportedFirmwareRelease(version: version(24000), nickname: "Upstream Preview",
                                                releaseDate: "2026-10-01", upstreamRevision: "future",
                                                targetHardware: .proxmark5)
        let catalog = FirmwareCatalog(latestSupported: FirmwareCatalog.local.historicalRestoreBaseline,
                                      latestUpstream: upstream, capabilities: FirmwareCatalog.local.capabilities)
        let snapshot = FirmwareManagerSnapshot.evaluate(profile: profile(device: "v4.24000-4-gabc123456"), catalog: catalog)
        #expect(snapshot.runtimeCompatibility == .communicating)
        #expect(snapshot.installedFirmware.channel == .development)
        #expect(snapshot.latestUpstream?.version == version(24000))
        #expect(snapshot.approvedUpdate == nil)
    }

    @Test func approvedPairIsSeparateFromReaderUsability() {
        let candidate = ApprovedPM5Firmware(set: FirmwareCatalog.local.historicalRestoreBaseline, source: .supported)
        let catalog = FirmwareCatalog(latestSupported: candidate.set, latestUpstream: nil,
                                      capabilities: [], approvedUpdate: candidate)
        let snapshot = FirmwareManagerSnapshot.evaluate(profile: profile(device: "custom-build"), catalog: catalog)
        #expect(snapshot.runtimeCompatibility == .communicating)
        #expect(snapshot.installedFirmware.channel == .unknown)
        #expect(snapshot.approvedUpdate == candidate)
        #expect(FirmwareCatalog.local.approvedUpdate == nil)
    }

    @Test func unapprovedUpdateAndMismatchedPairsFailClosed() throws {
        #expect(throws: FirmwareWorkflowError.self) { try FirmwareInstallTarget.update.validate() }
        let baseline = FirmwareCatalog.local.historicalRestoreBaseline
        let mismatched = FirmwareCompatibilitySet(identifier: "pm5-mismatched", release: baseline.release,
            requiredClientVersion: version(24000), requiredDeviceFirmwareVersion: baseline.release.version,
            package: nil)
        let catalog = FirmwareCatalog(latestSupported: baseline, latestUpstream: nil, capabilities: [],
            approvedUpdate: ApprovedPM5Firmware(set: mismatched, source: .supported))
        #expect(catalog.approvedUpdate == nil)
        #expect(FirmwareRestoreCatalog.production.approved.count == 1)
    }

    @Test func capabilityStatusIsIndependentOfFirmwareApproval() throws {
        let capability = try #require(FirmwareCatalog.local.capabilities.first)
        #expect(capability.name == "Battery Wireless Module")
        #expect(capability.upstream == .experimental)
        #expect(capability.proxCommand == .unsupported)
        #expect(capability.ble == .unavailable)
        #expect(capability.wifi == .unavailable)
    }

    private func version(_ release: Int) -> IcemanReleaseVersion {
        IcemanReleaseVersion(major: 4, release: release)
    }

    private func profile(
        client: String? = "Iceman/master/v4.21611-1714-gf76ae2b3f-suspect",
        device: String = "v4.21611-1714-gf76ae2b3f-suspect",
        isPM5: Bool = true
    ) -> DeviceProfile {
        DeviceProfile(
            hardware: DeviceHardwareIdentity(
                family: isPM5 ? .proxmark : .compatible,
                model: isPM5 ? "Proxmark5" : nil,
                variant: isPM5 ? "PM5" : nil,
                microcontroller: isPM5 ? "AT32F437" : nil,
                fpga: nil,
                flash: nil,
                externalFlash: nil
            ),
            firmware: DeviceFirmwareIdentity(
                name: "Iceman", version: device, branch: "master", revision: nil,
                buildDate: nil, bootromVersion: nil, osVersion: device,
                compiler: nil, clientVersion: client
            ),
            connection: DeviceConnectionIdentity(transport: .usb, endpoint: "fixture", state: .connected),
            capabilities: isPM5 ? [.firmwareManagement] : []
        )
    }
}
