import Foundation
import Testing
@testable import ProxCommand

struct BWMModelTests {
    @Test func parsesSourceDefinedTelemetryWithoutInventingAbsentBattery() throws {
        let raw = try BWMTestFixtures.status()
        let status = BWMOutputParser.status(raw)
        #expect(status.hostSupport == .confirmed)
        #expect(status.responsive)
        #expect(status.chargePercent == 74)
        #expect(status.fields["Battery current"] == "-82 mA (discharging)")
        #expect(status.rawOutput == raw)
        #expect(BWMOutputParser.status("BWM link baud....... 460800 bps\nBWM fw version...... unknown").responsive == false)
        #expect(BWMOutputParser.status("nothing available").chargePercent == nil)
        #expect(BWMOutputParser.status("something mentioned Battery SoC......... 90 %").chargePercent == nil)
    }

    @Test func duplicateOrMalformedTelemetryFailsClosed() {
        let status = BWMOutputParser.status("Battery SoC......... 75 %\nBattery SoC......... 95 %")
        #expect(status.chargePercent == nil)
        #expect(BWMOutputParser.status("Battery SoC......... 150 %").chargePercent == nil)
        #expect(BWMOutputParser.status("BWM fw version...... unknown (link unavailable)").responsive == false)
    }

    @Test func verificationWordingRequiresPositiveOrExplicitFailureEvidence() {
        #expect(BWMStatus().moduleDescription == "Not checked")
        #expect(!BWMOutputParser.status("BWM fw version...... not responding").responsive)
        #expect(!BWMOutputParser.status("BWM fw version...... ?").responsive)
        #expect(BWMOutputParser.status("BWM fw version...... unknown").moduleDescription == "Unable to determine")
        #expect(BWMOutputParser.status("[!] BWM wireless module not responding").moduleDescription == "Not responding")
        #expect(BWMOutputParser.status("BWM fw version...... v1.0.0").moduleDescription == "Verified")
    }

    @Test func wifiBuildsOneSafeStdinCommand() throws {
        let config = BWMWiFiConfiguration(ssid: "Workshop WiFi", password: "private-network", port: 7777, hostname: "pm5")
        #expect(try config.command() == "hw bwm wifi --ssid \"Workshop WiFi\" --pwd \"private-network\" --port 7777 --hostname pm5")
        #expect(BWMCommand.join(config).isSensitive)
        #expect(throws: BWMError.self) { try BWMWiFiConfiguration(ssid: "x;hw reset", password: "", port: 1, hostname: "").command() }
        #expect(throws: BWMError.self) { try BWMWiFiConfiguration(ssid: "x", password: "x\nx", port: 1, hostname: "").command() }
        #expect(throws: BWMError.self) { try BWMWiFiConfiguration(ssid: "x", password: "", port: 0, hostname: "").command() }
    }

    @Test func wifiDHCPAndStopAreDistinctFromConnected() {
        #expect(BWMOutputParser.wifi("[+] BWM WiFi associated, waiting for a DHCP lease...", port: 8888).state == .waitingForDHCP)
        let status = BWMOutputParser.wifi("[+] BWM on WiFi at 192.168.2.5", port: 8888)
        #expect(status.state == .connected && status.ip == "192.168.2.5" && status.port == 8888)
        #expect(BWMOutputParser.wifi("BWM WiFi connected, IP 127.0.0.1", port: 7777).state == .unknown)
        #expect(BWMOutputParser.wifi("BWM WiFi disabled (back to BLE-only)", port: 7777).state == .disabled)
        #expect(!BWMOutputParser.validIP("192.168.1.300"))
        #expect(!BWMOutputParser.validIP("device.local"))
    }

    @Test @MainActor func secretsNeverReachTerminalOrSnippets() throws {
        let secret = "wifi-password"
        let input = "hw bwm wifi --ssid office --pwd " + secret
        #expect(throws: TerminalCommandError.self) { try TerminalCommandPolicy.validate(input, readOnly: false) }
        #expect(throws: TerminalCommandError.self) { try TerminalCommandPolicy.validate("hw bwm upgrade -f image.bin", readOnly: false) }
        #expect(BWMOutputParser.safeProvisioningLine(input).isEmpty)
        #expect(BWMOutputParser.safeProvisioningLine("error: " + secret).isEmpty)
        #expect(BWMOutputParser.safeProvisioningLine("BWM on WiFi at 192.168.1.2") == "BWM on WiFi at 192.168.1.2")
        #expect(!BWMOutputParser.redacted("Pairing............ required (LE Secure Connections, passkey 482913)").contains("482913"))
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let snippets = TerminalSnippetStore(fileURL: file)
        #expect(throws: TerminalCommandError.self) { try snippets.add(command: input, metadata: nil) }
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func capacityRequiresAnExplicitValidValue() throws {
        #expect(try BWMCommand.capacity(750).input() == "hw bwm setcap --cap 750")
        #expect(throws: BWMError.self) { try BWMCommand.capacity(0).input() }
        #expect(throws: BWMError.self) { try BWMCommand.capacity(32001).input() }
        #expect(BWMCommand.name("My PM5").restartsConnection)
        #expect(throws: BWMError.self) { try BWMCommand.pairing(true, "123").input() }
    }

    @Test func wirelessRestrictsOnlyKnownRealtimePaths() {
        #expect(!BWMTransportPolicy.permits("lf cotag reader"))
        #expect(!BWMTransportPolicy.permits("lf read --realtime"))
        for command in ["hf search", "lf search", "lf read", "hf iclass dump --ns", "mem dump", "hf iclass chk", "hf iclass sim"] {
            #expect(BWMTransportPolicy.permits(command))
        }
    }
}

nonisolated enum BWMTestFixtures {
    static var root: URL { Bundle(for: BWMFixtureBundle.self).resourceURL! }
    static func status() throws -> String { try String(contentsOf: root.appending(path: "hw-status-source.txt"), encoding: .utf8) }
    static func image() -> Data {
        var bytes = [UInt8](repeating: 0, count: 304)
        bytes[0] = 0xE9; bytes[1] = 1; bytes[12] = 12
        bytes[28] = 0; bytes[29] = 1
        bytes.replaceSubrange(32..<36, with: [0x32, 0x54, 0xCD, 0xAB])
        let version = Array("v1.0.0-14-g4818511".utf8)
        bytes.replaceSubrange(48..<(48 + version.count), with: version)
        let name = Array("proxmark5_ble_wifi_module".utf8)
        bytes.replaceSubrange(80..<(80 + name.count), with: name)
        bytes[303] = bytes[32..<288].reduce(UInt8(0xEF), ^)
        return Data(bytes)
    }
    static func provenance(_ data: Data) throws -> BWMArtifactProvenance {
        BWMArtifactProvenance(repository: BWMArtifactProvenance.repository, workflow: BWMArtifactProvenance.workflow,
            runID: 34853348446, artifactID: 10352001408, artifactName: "proxmark5_bwm_master", branch: "master",
            revision: "4818511a2b179c61f80f54b5f825428cba51deb8", downloadedAt: .now,
            artifactDigest: "sha256:" + String(repeating: "a", count: 64),
            image: try BWMFirmwareImage.validate(data, filename: BWMFirmwareImage.filename))
    }
}

private final class BWMFixtureBundle {}
