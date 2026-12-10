import Foundation

struct DeviceFirmwareComponentStatus: Equatable, Identifiable {
    let kind: FirmwareComponentKind
    let installed: String
    let available: String
    let status: String
    let canDownload: Bool
    let canInstall: Bool

    var id: FirmwareComponentKind { kind }
}

enum DeviceFirmwareComponents {
    static func statuses(profile: DeviceProfile?, target: SupportedFirmwareRelease?,
                         downloaded: Bool, clientReady: Bool, canOperate: Bool) -> [DeviceFirmwareComponentStatus] {
        let mainOverview = target.map {
            FirmwareOverview(installedRaw: profile?.firmware.version, supported: $0, downloaded: downloaded)
        }
        let main = DeviceFirmwareComponentStatus(
            kind: .fullimage,
            installed: profile == nil ? "Not checked" : mainOverview?.installed == "Unknown" ? "Unable to determine" : (mainOverview?.installed ?? "Unable to determine"),
            available: target.map(FirmwareVersionLabel.release) ?? "No approved update",
            status: mainOverview?.status ?? "No approved update",
            canDownload: target != nil && !downloaded && clientReady && canOperate,
            canInstall: target != nil && downloaded && clientReady && canOperate
        )
        let bootrom = DeviceFirmwareComponentStatus(
            kind: .bootrom,
            installed: cleanBootromVersion(profile?.firmware.bootromVersion),
            available: "First-time / recovery",
            status: "Normally left unchanged after initial setup",
            canDownload: false,
            canInstall: false
        )
        let bwm = DeviceFirmwareComponentStatus(
            kind: .bwm,
            installed: "Not checked",
            available: "No approved update",
            status: "Not supported",
            canDownload: false,
            canInstall: false
        )
        return [main, bootrom, bwm]
    }

    static func cleanBootromVersion(_ raw: String?) -> String {
        guard let raw, let version = IcemanReleaseVersion.normalize(raw) else { return "Unable to determine" }
        return raw == version.description ? version.description : version.description + " (Development Build)"
    }
}
