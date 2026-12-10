import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct DeviceFirmwareComponentTests {
    private let target = FirmwareCatalog.local.latestSupported.release

    private func profile(_ output: String) throws -> DeviceProfile {
        try #require(DeviceProfileParser.parse(output,
            endpoint: ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem2101")))
    }

    private func fixture() throws -> String {
        let url = try #require(Bundle(for: DeviceFirmwareComponentFixture.self)
            .url(forResource: "pm5-hw-version-live", withExtension: "txt"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    @Test func routineComponentsHaveIndependentAvailabilityAndActions() throws {
        let states = DeviceFirmwareComponents.statuses(profile: try profile(fixture()), target: target,
                                                       downloaded: false, clientReady: true, canOperate: true)
        #expect(states.map(\.kind) == [.fullimage, .bootrom, .bwm])
        #expect(states[0].installed == "v4.21611 (Development Build)")
        #expect(states[0].available == "v4.23346 (Frosty Lemon)")
        #expect(states[0].canDownload)
        #expect(!states[0].canInstall)
        #expect(states.dropFirst().allSatisfy { !$0.canDownload && !$0.canInstall })
        #expect(states[1].available == "First-time / recovery")
        #expect(states[2].available == "No approved update")
        #expect(states[1].installed == "v4.21611 (Development Build)")
        #expect(states[2].installed == "Not checked")
    }

    @Test func downloadChangesOnlyMainFirmwareAction() throws {
        let before = DeviceFirmwareComponents.statuses(profile: try profile(fixture()), target: target,
                                                        downloaded: false, clientReady: true, canOperate: true)
        let after = DeviceFirmwareComponents.statuses(profile: try profile(fixture()), target: target,
                                                       downloaded: true, clientReady: true, canOperate: true)
        #expect(!after[0].canDownload)
        #expect(after[0].canInstall)
        #expect(after[0].status == "Downloaded · ready to install")
        #expect(Array(before.dropFirst()) == Array(after.dropFirst()))
    }

    @Test func mainFirmwareAtTargetDoesNotClaimOtherComponentsUpdated() throws {
        let current = try fixture().replacingOccurrences(of: "v4.21611-1714-gf76ae2b3f-suspect",
                                                          with: "v4.23346")
        let states = DeviceFirmwareComponents.statuses(profile: try profile(current), target: target,
                                                       downloaded: true, clientReady: true, canOperate: true)
        #expect(states[0].installed == "v4.23346 (Frosty Lemon)")
        #expect(states[0].status == "Latest Supported installed")
        #expect(states[1].installed == "v4.23346")
        #expect(states[1].available == "First-time / recovery")
        #expect(states[2].available == "No approved update")
        #expect(FirmwareInstallPresentation.standard(target: FirmwareCatalog.local.latestSupported)
            .components.filter(\.isIncluded).map(\.kind) == [.fullimage])
    }

    @Test func unverifiedClientAndUnknownArtifactDisableAllActions() throws {
        let blocked = DeviceFirmwareComponents.statuses(profile: try profile(fixture()), target: target,
                                                         downloaded: true, clientReady: false, canOperate: true)
        let noArtifact = DeviceFirmwareComponents.statuses(profile: try profile(fixture()), target: nil,
                                                            downloaded: false, clientReady: true, canOperate: true)
        #expect(blocked.allSatisfy { !$0.canInstall })
        #expect(noArtifact.allSatisfy { !$0.canDownload && !$0.canInstall })
    }

    @Test func officialPM5OutputDoesNotFabricateFPGAVersion() throws {
        let raw = try fixture()
        let parsed = try profile(raw)
        #expect(parsed.hardware.fpga == nil)
        let injected = raw + "\n  FPGA firmware... unrelated terminal text\n"
        #expect(try profile(injected).hardware.fpga == nil)
        #expect(!DeviceFirmwareComponents.statuses(profile: parsed, target: target, downloaded: false,
                                                  clientReady: true, canOperate: true).contains { $0.kind == .fpga })
    }

    @Test func bootromBuildIsCleanInNormalUIAndRawEvidenceRemains() throws {
        let parsed = try profile(fixture())
        #expect(parsed.firmware.bootromVersion?.contains("-suspect") == true)
        let states = DeviceFirmwareComponents.statuses(profile: parsed, target: target,
                                                       downloaded: false, clientReady: true, canOperate: true)
        #expect(states[1].installed == "v4.21611 (Development Build)")
        #expect(!states.map(\.installed).joined().contains("-suspect"))
        #expect(!states.map(\.installed).joined().contains("Iceman/master"))
        #expect(!states.map(\.installed).joined().contains("gf76ae2b3f"))
        #expect(DeviceFirmwareComponents.cleanBootromVersion(nil) == "Unable to determine")
        #expect(DeviceFirmwareComponents.cleanBootromVersion("malformed") == "Unable to determine")
    }

    @Test func newFullimagePackageDoesNotRequireBootromAndOldPackageRemainsValid() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let set = FirmwareCatalog.local.latestSupported
        for (component, path) in [(FirmwareComponent.client, "client/proxmark3"),
                                  (.fullimage, "firmware/fullimage.elf"),
                                  (.clientResources, "client/resources.txt")] {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(component.rawValue.utf8).write(to: url)
        }
        let required: [(FirmwareComponent, String)] = [(.client, "client/proxmark3"),
                                                       (.fullimage, "firmware/fullimage.elf"),
                                                       (.clientResources, "client/resources.txt")]
        let records = try required.map { try LocalFirmwareManifest.record($0.0, path: $0.1, in: root) }
        let modern = LocalFirmwareManifest(compatibilitySetIdentifier: set.identifier, source: .supported,
                                           clientVersion: set.release.version.description,
                                           deviceFirmwareVersion: set.release.version.description,
                                           components: records, preparationStatus: .verified, createdAt: .now)
        try modern.verify(in: root, set: set)
        let bootrom = root.appending(path: "firmware/bootrom.elf")
        try Data("older package".utf8).write(to: bootrom)
        let older = LocalFirmwareManifest(compatibilitySetIdentifier: set.identifier, source: .supported,
                                          clientVersion: set.release.version.description,
                                          deviceFirmwareVersion: set.release.version.description,
                                          components: records + [try LocalFirmwareManifest.record(.bootrom, path: "firmware/bootrom.elf", in: root)],
                                          preparationStatus: .verified, createdAt: .now)
        try older.verify(in: root, set: set)
        try Data("changed".utf8).write(to: bootrom)
        #expect(throws: FirmwarePreparationError.integrityMismatch) { try older.verify(in: root, set: set) }
    }
}

private final class DeviceFirmwareComponentFixture {}
