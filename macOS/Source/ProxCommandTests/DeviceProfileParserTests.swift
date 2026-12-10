import Foundation
import Testing
@testable import ProxCommand

struct DeviceProfileParserTests {
    private func liveOutput() throws -> String {
        let url = try #require(Bundle(for: DeviceProfileFixtureBundle.self).url(forResource: "pm5-hw-version-live", withExtension: "txt"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    @Test func identifiesPM5FromExactLiveFixture() throws {
        let endpoint = ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem2101")
        let profile = try #require(DeviceProfileParser.parse(try liveOutput(), endpoint: endpoint))
        #expect(profile.hardware.family == .proxmark)
        #expect(profile.hardware.model == "Proxmark5")
        #expect(profile.hardware.variant == "PM5")
        #expect(profile.hardware.microcontroller == "AT32F437")
        #expect(profile.hardware.flash == "1024 KB, Used: 355043 bytes (34%)")
        #expect(profile.hardware.externalFlash == "present")
        #expect(profile.hardware.fpga == nil)
        #expect(profile.hardware.uniqueIdentifier == "0X180A590000C064540217B40D")
        #expect(profile.firmware.name == "Iceman")
        #expect(profile.firmware.version == "v4.21611-1714-gf76ae2b3f-suspect")
        #expect(profile.firmware.rawBuildString == "Iceman/master/v4.21611-1714-gf76ae2b3f-suspect 2026-09-16 08:46:11 0cf15dcf2")
        #expect(profile.firmware.branch == "master")
        #expect(profile.firmware.revision == nil)
        #expect(profile.firmware.buildDate == "2026-09-16 08:46:11")
        #expect(profile.firmware.bootromVersion == profile.firmware.osVersion)
        #expect(profile.firmware.clientVersion == "Iceman/master/release")
        #expect(profile.connection.transport == .usb)
        #expect(profile.connection.endpoint == endpoint.address)
        #expect(profile.connection.state == .connected)
        #expect(profile.isFirmwareManagementEligible)
        #expect(PM5InstalledFirmwareIdentity(profile: profile).exactSourceCommit == nil)
    }

    @Test func keepsHardwareAndFirmwareIdentitySeparate() throws {
        let profile = try #require(DeviceProfileParser.parse(
            try liveOutput(),
            endpoint: ConnectionEndpoint(transport: .usb, address: "device")
        ))
        #expect(profile.hardware.displayName == "Proxmark5")
        #expect(profile.firmware.displayName == "Iceman v4.21611-1714-gf76ae2b3f-suspect")
        #expect(profile.firmware.publicDisplayName == "v4.21611 (Development Build)")
        #expect(profile.hardware.variant != profile.firmware.name)
    }

    @Test func unknownCompatibleHardwareIsNotPromotedToPM5() throws {
        let raw = try liveOutput()
            .replacingOccurrences(of: "[ Proxmark5 ]", with: "[ Proxmark3 ]")
            .replacingOccurrences(of: "Firmware.................. PM5", with: "Firmware.................. PM3 GENERIC")
            .replacingOccurrences(of: "--= uC: AT32F437", with: "--= uC: AT91SAM7S512")
        let profile = try #require(DeviceProfileParser.parse(
            raw,
            endpoint: ConnectionEndpoint(transport: .ble, address: "Unidentified Device")
        ))
        #expect(profile.hardware.family == .compatible)
        #expect(profile.hardware.model == "Proxmark3 family")
        #expect(profile.hardware.variant == nil)
        #expect(DeviceOperationProfiles.profile(for: profile) == nil)
        #expect(profile.firmware.name == "Iceman")
        #expect(profile.connection.transport == .ble)
        #expect(!profile.isFirmwareManagementEligible)
    }

    @Test func ambiguousAndMalformedOutputFailsSafely() throws {
        let endpoint = ConnectionEndpoint(transport: .usb, address: "device")
        #expect(DeviceProfileParser.parse("PM5 running Iceman", endpoint: endpoint) == nil)
        #expect(DeviceProfileParser.parse("[ Proxmark5 ]\nFirmware.................. PM5", endpoint: endpoint) == nil)
        let duplicate = try liveOutput() + "\n  OS......... Iceman/master/v9.0 2026-01-01 00:00:00 deadbeef\n"
        #expect(DeviceProfileParser.parse(duplicate, endpoint: endpoint) == nil)
    }

    @Test func clientBuildVersionExcludesTrailingRevision() throws {
        let raw = try liveOutput().replacingOccurrences(of: "Iceman/master/release (git)-suspect  0cf15dcf2", with: "Iceman/master/v4.23346  7f393a07")
        let profile = try #require(DeviceProfileParser.parse(raw, endpoint: ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem2101")))
        #expect(profile.firmware.clientVersion == "Iceman/master/v4.23346")
    }

    @Test func knownReleaseHeadlineKeepsRawFirmwareMetadata() throws {
        let raw = try liveOutput().replacingOccurrences(of: "v4.21611-1714-gf76ae2b3f-suspect", with: "v4.23346")
        let profile = try #require(DeviceProfileParser.parse(raw,
            endpoint: ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem2101")))
        #expect(profile.firmware.publicDisplayName == "Frosty Lemon · v4.23346")
        #expect(profile.firmware.rawBuildString?.contains("Iceman/master/v4.23346") == true)
    }

    @Test func manuallyInstalledDevelopmentAndUnknownPM5RemainUsable() throws {
        let endpoint = ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem2101")
        let developmentOutput = try liveOutput().replacingOccurrences(
            of: "v4.21611-1714-gf76ae2b3f-suspect", with: "v4.23346-300-gabc123def-suspect")
        let development = try #require(DeviceProfileParser.parse(developmentOutput, endpoint: endpoint,
                                                                  expectedFamily: .proxmark5))
        #expect(PM5InstalledFirmwareIdentity(profile: development).channel == .development)
        #expect(DeviceOperationProfiles.profile(for: development)?.permits(.scan) == true)
        #expect(DeviceOperationProfiles.profile(for: development)?.permits(.terminal) == true)
        let unknownOutput = try liveOutput().replacingOccurrences(
            of: "v4.21611-1714-gf76ae2b3f-suspect", with: "custom-user-build")
        let unknown = try #require(DeviceProfileParser.parse(unknownOutput, endpoint: endpoint,
                                                              expectedFamily: .proxmark5))
        #expect(PM5InstalledFirmwareIdentity(profile: unknown).channel == .unknown)
        #expect(DeviceOperationProfiles.profile(for: unknown)?.permits(.scan) == true)
        #expect(DeviceOperationProfiles.profile(for: unknown)?.permits(.read) == true)
        #expect(DeviceOperationProfiles.profile(for: unknown)?.permits(.terminal) == true)
        #expect(FirmwareCatalog.local.approvedUpdate == nil)
    }

    @Test func missingFirmwareLabelDoesNotInventIdentityOrBlockVerifiedPM5Reader() throws {
        let output = try liveOutput().components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("OS.........") }
            .joined(separator: "\n")
        let profile = try #require(DeviceProfileParser.parse(output,
            endpoint: ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem2101"),
            expectedFamily: .proxmark5))
        #expect(profile.firmware.version == "Unknown")
        #expect(PM5InstalledFirmwareIdentity(profile: profile).channel == .unknown)
        #expect(DeviceOperationProfiles.profile(for: profile)?.permits(.scan) == true)
    }
}

private final class DeviceProfileFixtureBundle {}
