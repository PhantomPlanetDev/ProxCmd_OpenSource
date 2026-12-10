import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct DeviceProfileSeparationTests {
    private func fixture(_ name: String, fileExtension: String = "txt") throws -> URL {
        try #require(Bundle(for: DeviceProfileSeparationFixtureBundle.self)
            .url(forResource: name, withExtension: fileExtension))
    }

    private func profile(model: String, variant: String, flash: String) -> DeviceProfile {
        var hardware = DeviceHardwareIdentity(family: .proxmark, model: model, variant: variant,
                                              microcontroller: "AT91SAM7S512", fpga: nil,
                                              flash: flash, externalFlash: nil)
        hardware.identificationEvidence = .verifiedHardwareVariant
        return DeviceProfile(
            hardware: hardware,
            firmware: DeviceFirmwareIdentity(name: "Iceman", version: "v4.23346", branch: "master",
                                             revision: nil, buildDate: nil, bootromVersion: nil,
                                             osVersion: "v4.23346", compiler: nil, clientVersion: nil),
            connection: DeviceConnectionIdentity(transport: .simulated, endpoint: "fixture", state: .connected),
            capabilities: []
        )
    }

    private func package(_ profile: DeviceOperationProfile, version: String) -> DevicePreparedPackage {
        DevicePreparedPackage(owner: profile.family, track: profile.firmwareTrack,
                              releaseVersion: version, sourceRevision: "fixture-revision",
                              clientSHA256: String(repeating: "a", count: 64),
                              resourceSHA256: String(repeating: "b", count: 64),
                              preparedAt: Date(timeIntervalSince1970: 1000), status: .verified)
    }

    @Test func fourProfilesRemainIndependent() {
        let profiles = [DeviceOperationProfiles.proxmark5, DeviceOperationProfiles.proxmark3,
                        DeviceOperationProfiles.proxmark3Easy, DeviceOperationProfiles.iCopyXFlash]
        #expect(Set(profiles.map(\.identifier)).count == 4)
        #expect(Set(profiles.map(\.family)).count == 4)
        #expect(Set(profiles.map(\.firmwareTrack)).count == 4)
        #expect(Set(profiles.compactMap(\.clientResourceProfileID)).count == 4)
    }

    @Test func upstreamPm3FamilyOutputDoesNotGuessOriginalOrEasy() throws {
        for name in ["pm3-512-source-derived.txt", "pm3-256-source-derived.txt"] {
            let output = try String(contentsOf: fixture(String(name.dropLast(4))), encoding: .utf8)
            let parsed = try #require(DeviceProfileParser.parse(output,
                endpoint: ConnectionEndpoint(transport: .simulated, address: "fixture")))
            #expect(parsed.hardware.displayName == "Proxmark3 family")
            #expect(DeviceOperationProfiles.profile(for: parsed) == nil)
            #expect(!parsed.capabilities.contains(.firmwareManagement))
            #expect(!parsed.capabilities.contains(.scan))
        }
    }

    @Test func pm3AndEasyRequireSeparatePositiveVariantAnd512KB() {
        let original = profile(model: "Proxmark3", variant: "Original", flash: "512 KB")
        #expect(DeviceOperationProfiles.profile(for: original) == DeviceOperationProfiles.proxmark3)
        #expect(DeviceProvenance.family(for: original) == .proxmark3)
        #expect(DeviceOperationProfiles.profile(for: profile(model: "Proxmark3 Easy", variant: "512 KB", flash: "512 KB")) == DeviceOperationProfiles.proxmark3)
        #expect(DeviceOperationProfiles.profile(for: profile(model: "Proxmark3 Easy", variant: "256 KB", flash: "256 KB")) == nil)
        #expect(DeviceOperationProfiles.profile(for: profile(model: "Proxmark3", variant: "Unknown", flash: "512 KB")) == DeviceOperationProfiles.proxmark3)
        #expect(DeviceOperationProfiles.profile(for: profile(model: "Proxmark3 Easy", variant: "512 KB", flash: "Unknown")) == nil)
        #expect(DeviceOperationProfiles.profile(for: profile(model: "Proxmark3", variant: "Original", flash: "512 KB"))?.permits(.firmwareManagement) == false)
    }

    @Test func iCopyFlashRequiresPositiveParentIdentityAndRejectsNoFlash() {
        var hardware = DeviceHardwareIdentity(family: .iCopyX, model: "iCopy-X", variant: "Flash",
                                              microcontroller: nil, fpga: nil, flash: nil,
                                              externalFlash: nil)
        var device = profile(model: "Proxmark3", variant: "Original", flash: "512 KB")
        device = DeviceProfile(hardware: hardware, firmware: device.firmware,
                               connection: device.connection, capabilities: [])
        #expect(DeviceOperationProfiles.profile(for: device) == nil)
        hardware.identificationEvidence = .verifiedHardwareVariant
        device = DeviceProfile(hardware: hardware, firmware: device.firmware,
                               connection: device.connection, capabilities: [])
        #expect(DeviceOperationProfiles.profile(for: device) == DeviceOperationProfiles.iCopyXFlash)
        #expect(!DeviceOperationProfiles.iCopyXFlash.permits(.firmwareManagement))
        hardware = DeviceHardwareIdentity(family: .iCopyX, model: "iCopy-X", variant: "NoFlash",
                                          microcontroller: nil, fpga: nil, flash: nil,
                                          externalFlash: nil, identificationEvidence: .verifiedHardwareVariant)
        device = DeviceProfile(hardware: hardware, firmware: device.firmware,
                               connection: device.connection, capabilities: [])
        #expect(DeviceOperationProfiles.profile(for: device) == nil)
    }

    @Test func unidentifiedSimulatedConnectionCannotRunRFIDAndClearsOnDisconnect() async throws {
        let version = try String(contentsOf: fixture("pm3-512-source-derived"), encoding: .utf8)
        let transport = SimulatedDeviceTransport(fixtures: ["pm5-version": version])
        let connection = ConnectionModel(transport: transport, clientURL: URL(fileURLWithPath: "/usr/bin/true"),
                                         automaticallyConnect: false)
        connection.connect()
        try await Task.sleep(for: .milliseconds(20))
        #expect(connection.status == .failed)
        #expect(connection.operationProfile == nil)
        #expect(!connection.canExecute)
        connection.execute(.hfSearch)
        #expect(transport.sentCommands == [.version])
        connection.disconnect()
        #expect(connection.operationProfile == nil)
        #expect(connection.deviceProfile == nil)
    }

    @Test func packagesAndVersionStateDoNotCrossProfiles() throws {
        let pm5 = DeviceOperationProfiles.proxmark5
        let pm3 = DeviceOperationProfiles.proxmark3
        let easy = DeviceOperationProfiles.proxmark3Easy
        let iCopy = DeviceOperationProfiles.iCopyXFlash
        var inventory = DevicePackageInventory()
        inventory.record(package(pm5, version: "v4.23346"))
        inventory.record(package(pm3, version: "v4.21611"))
        inventory.record(package(easy, version: "v4.23346"))
        inventory.record(package(iCopy, version: "1.1.5"))
        let versionsURL = try fixture("icopy-x-flash-v1.1.5-user-reported", fileExtension: "json")
        let iCopyVersions = try JSONDecoder().decode(DeviceInstalledVersions.self, from: Data(contentsOf: versionsURL))
        inventory.recordInstalled(iCopyVersions, for: .iCopyX)
        #expect(inventory.package(for: pm5)?.releaseVersion == "v4.23346")
        #expect(inventory.package(for: pm3)?.releaseVersion == "v4.21611")
        #expect(inventory.package(for: easy)?.releaseVersion == "v4.23346")
        #expect(inventory.package(for: iCopy)?.releaseVersion == "1.1.5")
        #expect(inventory.installedVersions(for: iCopy)?.proxmark == "v4.23346")
        #expect(inventory.installedVersions(for: iCopy)?.hmi == nil)
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DevicePackageStore(url: root.appending(path: "Device Packages/inventory.json"))
        try store.save(inventory)
        inventory.record(package(pm3, version: "v4.23346"))
        #expect(inventory.package(for: easy)?.releaseVersion == "v4.23346")
        #expect(inventory.package(for: iCopy)?.releaseVersion == "1.1.5")
        #expect(try store.load().package(for: pm3)?.releaseVersion == "v4.21611")
        #expect(try store.load().package(for: easy)?.releaseVersion == "v4.23346")
    }

    @Test func profileAwareClientSelectionRejectsCrossFamilyPackage() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let executable = root.appending(path: "proxmark3")
        try Data().write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let pm3Package = ClientResourceProfile(identifier: "pm3-frosty-lemon", family: .proxmark3,
                                               rootURL: root, executableName: "proxmark3", requiredDirectories: [])
        #expect(DeviceClientSelection.client(for: DeviceOperationProfiles.proxmark3Easy, profiles: [pm3Package]) == nil)
        #expect(DeviceClientSelection.client(for: DeviceOperationProfiles.iCopyXFlash, profiles: [pm3Package]) == nil)
    }

    @Test func provenanceKeepsPm3EasySeparateFromPm3AndICopy() {
        let events = [DeviceProvenanceEvent(family: .proxmark3, role: .read),
                      DeviceProvenanceEvent(family: .proxmark3Easy, role: .read),
                      DeviceProvenanceEvent(family: .iCopyX, role: .read)]
        #expect(DeviceProvenance.badges(for: events) == [.proxmark3, .iCopyX])
    }
}

private final class DeviceProfileSeparationFixtureBundle {}
