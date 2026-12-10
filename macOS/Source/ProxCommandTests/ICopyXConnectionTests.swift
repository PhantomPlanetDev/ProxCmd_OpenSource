import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct ICopyXConnectionTests {
    private func liveVersion() throws -> String {
        let url = try #require(Bundle(for: ICopyXFixtureBundle.self)
            .url(forResource: "icopy-x-flash-hw-version-unified-live", withExtension: "txt"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    @Test func exactLiveIdentitySelectsICopyXOnlyWithPCModeRoute() throws {
        let output = try liveVersion()
        let endpoint = ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem-fixture")
        let generic = try #require(DeviceProfileParser.parse(output, endpoint: endpoint))
        #expect(generic.hardware.displayName == "Proxmark3 family")
        #expect(DeviceOperationProfiles.profile(for: generic) == nil)
        #expect(DeviceProfileParser.parse(output, endpoint: endpoint, expectedFamily: .proxmark5) == nil)
        let identified = try #require(DeviceProfileParser.parse(output, endpoint: endpoint,
                                                                  expectedFamily: .iCopyX))
        #expect(identified.hardware.family == .iCopyX)
        #expect(identified.hardware.model == "iCopy-X")
        #expect(identified.hardware.variant == "Flash")
        #expect(identified.hardware.fpga == "fpga_icopyx_hf.ncd")
        #expect(identified.hardware.flash?.hasPrefix("512K bytes") == true)
        #expect(identified.hardware.externalFlash == "present")
        #expect(identified.firmware.version == "v4.23346-suspect")
        #expect(identified.publicFirmwareName == "Internal PM v4.23346 (Frosty Lemon)")
        #expect(identified.hardware.reportedFirmwareModel == "PM3 GENERIC")
        #expect(identified.firmware.clientVersion?.hasPrefix("Iceman/HEAD/v4.23346") == true)
        #expect(identified.capabilities == [.scan, .cardInformation, .em410xEmulation,
                                            .hidProxEmulation, .iclassEmulation, .iclassKeyCheck])
        #expect(!identified.isFirmwareManagementEligible)
        #expect(DeviceOperationProfiles.profile(for: identified) == DeviceOperationProfiles.iCopyXFlash)
    }

    @Test func changedOrMissingHardwareEvidenceFailsClosed() throws {
        let output = try liveVersion()
        let endpoint = ConnectionEndpoint(transport: .usb, address: "fixture")
        for altered in [
            output.replacingOccurrences(of: "fpga_icopyx_hf.ncd image", with: "fpga_unknown.ncd image"),
            output.replacingOccurrences(of: "AT91SAM7S512 Rev A", with: "AT91SAM7S256 Rev A"),
            output.replacingOccurrences(of: "512K bytes", with: "256K bytes"),
            output.replacingOccurrences(of: "Firmware.................. PM3 GENERIC", with: "Firmware.................. PM5"),
            output.replacingOccurrences(of: "External flash............ present", with: "External flash............ absent")
        ] {
            #expect(DeviceProfileParser.parse(altered, endpoint: endpoint, expectedFamily: .iCopyX) == nil)
        }
    }

    @Test func simulatedICopyXRouteUsesUnifiedClientAndOwnFeatureProfile() async throws {
        let transport = SimulatedDeviceTransport(fixtures: ["pm5-version": try liveVersion(),
                                                        "iclass-scan": "[?] Unparsed scan\n",
                                                        "lf-no-tag": "[!] No known tags found\n"])
        let connection = ConnectionModel(transport: transport,
                                         clientURL: URL(fileURLWithPath: "/usr/bin/true"),
                                         initialRoute: nil, automaticallyConnect: false)
        #expect(connection.selectedRoute == nil)
        #expect(!connection.canConnect)
        connection.selectedRoute = .iCopyXFlash
        connection.connect()
        try await Task.sleep(for: .milliseconds(25))
        #expect(connection.status == .connected)
        #expect(connection.activeRoute == .iCopyXFlash)
        #expect(transport.connectedExecutable?.path == "/usr/bin/true")
        #expect(connection.connectedDeviceName == "iCopy-X Flash")
        #expect(connection.connectedFirmwareName == "Internal PM v4.23346 (Frosty Lemon)")
        #expect(connection.operationProfile == DeviceOperationProfiles.iCopyXFlash)
        #expect(connection.canExecute)
        #expect(!connection.canReadCard)
        #expect(connection.canUseTerminal)
        #expect(connection.reserveForFirmware() == nil)
        connection.execute(.hfSearch)
        try await Task.sleep(for: .milliseconds(25))
        connection.execute(.lfSearch)
        try await Task.sleep(for: .milliseconds(25))
        #expect(transport.sentCommands == [.version, .hfSearch, .lfSearch])
        connection.readOnlyMode = false
        #expect(try TerminalCommandPolicy.validate("hw version", readOnly: true) == "hw version")
        connection.disconnect()
        #expect(connection.operationProfile == nil)
    }

    @Test func wrongDefaultRouteCannotPromoteICopyXToPM5OrHistory() async throws {
        let transport = SimulatedDeviceTransport(fixtures: ["pm5-version": try liveVersion()])
        let connection = ConnectionModel(transport: transport,
                                         clientURL: URL(fileURLWithPath: "/usr/bin/false"),
                                         automaticallyConnect: false)
        let file = FileManager.default.temporaryDirectory
            .appending(path: "icopy-history-\(UUID().uuidString).json")
        let history = DeviceHistory(file: file)
        connection.onActivity = { profile, kind in history.record(kind, profile: profile) }
        connection.connect()
        try await Task.sleep(for: .milliseconds(25))
        #expect(connection.status == .failed)
        #expect(connection.deviceProfile == nil)
        #expect(connection.connectedDeviceName == nil)
        #expect(connection.scanUnavailableReason == nil)
        #expect(history.devices.isEmpty)
        #expect(history.activities.isEmpty)
        #expect(transport.connectedExecutable?.path == "/usr/bin/false")
        try? FileManager.default.removeItem(at: file)
    }

    @Test func iCopyXHistoryKeepsFamilyWithoutFabricatingPhysicalIdentity() async throws {
        let transport = SimulatedDeviceTransport(fixtures: ["pm5-version": try liveVersion(),
                                                        "iclass-scan": "[?] Unparsed scan\n",
                                                        "lf-no-tag": "[!] No known tags found\n"])
        let connection = ConnectionModel(transport: transport,
                                         clientURL: URL(fileURLWithPath: "/usr/bin/true"),
                                         initialRoute: .iCopyXFlash, automaticallyConnect: false)
        let file = FileManager.default.temporaryDirectory
            .appending(path: "icopy-history-\(UUID().uuidString).json")
        let history = DeviceHistory(file: file)
        connection.onActivity = { profile, kind in history.record(kind, profile: profile) }
        connection.connect()
        try await Task.sleep(for: .milliseconds(25))
        connection.execute(.hfSearch)
        try await Task.sleep(for: .milliseconds(25))
        #expect(history.activities.map(\.kind) == [.hfScan, .connected])
        #expect(history.activities.allSatisfy { $0.deviceName == "iCopy-X Flash" && $0.deviceFamily == .iCopyX })
        #expect(history.devices.isEmpty)
        #expect(history.dashboard(for: nil).scans == 1)
        let reopened = DeviceHistory(file: file)
        #expect(reopened.activities.count == 2)
        #expect(reopened.activities.allSatisfy { $0.deviceFamily == .iCopyX })
        #expect(reopened.dashboard(for: nil).scans == 1)
        try? FileManager.default.removeItem(at: file)
    }

    @Test func lfSearchKeepsCompletionMarkerOutOfLiveInputStream() {
        #expect(ClientProcess.commandInput("lf search", marker: "marker", inlineCompletion: true) ==
                "lf search;rem marker\n")
        #expect(ClientProcess.commandInput("hf search", marker: "marker", inlineCompletion: false) ==
                "hf search\nrem marker\n")
    }
}

private final class ICopyXFixtureBundle {}
