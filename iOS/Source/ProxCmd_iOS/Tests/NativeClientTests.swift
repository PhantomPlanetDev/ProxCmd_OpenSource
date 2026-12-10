import XCTest
import Foundation
import UIKit
@testable import ProxCmd_Community

nonisolated private final class NativePeer: @unchecked Sendable {
    private let lock = NSLock()
    let engine = NativeClientEngine.shared
    let version: UInt8
    let fragmented: Bool
    let malformed: Bool
    let coalesced: Bool
    let iclassDumpSuccess: Bool
    private let delivery = DispatchQueue(label: "NativePeer.Delivery")
    private var frames: [Data] = []
    private var text = ""
    var holdPing = false
    init(version: UInt8 = UInt8(pc_capabilities_version()), fragmented: Bool = false, malformed: Bool = false, coalesced: Bool = false, iclassDumpSuccess: Bool = false) {
        self.version = version; self.fragmented = fragmented; self.malformed = malformed; self.coalesced = coalesced
        self.iclassDumpSuccess = iclassDumpSuccess
    }
    var commands: [UInt16] { lock.withLock { frames.map { UInt16($0[6]) | UInt16($0[7]) << 8 } } }
    var output: String { lock.withLock { text } }
    var encodedFramesValid: Bool { lock.withLock { frames.allSatisfy { data in data.withUnsafeBytes { fixture_valid_command($0.bindMemory(to: UInt8.self).baseAddress, data.count) == 1 } } } }
    func attach() {
        engine.configure(send: { [self] data, completion in
            lock.withLock { frames.append(data) }
            completion(true)
            let command = UInt16(data[6]) | UInt16(data[7]) << 8
            let length = Int(UInt16(data[4]) | UInt16(data[5]) << 8) & 0x7fff
            if command == 0x0109 {
                if lock.withLock({ holdPing }) { return }
                respond(command, payload: data.subdata(in: 8..<(8 + length)))
            } else if command == 0x0112 {
                var bytes = [UInt8](repeating: 0, count: 128)
                let length = fixture_capabilities(&bytes, bytes.count, version)
                respond(command, payload: Data(bytes.prefix(length)))
            } else if command == 0x0396 {
                respond(command, payload: Data([1] + [UInt8](repeating: 0, count: 12) + [1,2,3,4,5,6,7,8]))
            } else if command == 0x0394 {
                if iclassDumpSuccess {
                    var header = Data(repeating: 0, count: 48)
                    header.replaceSubrange(0..<16, with: [1,2,3,4,5,6,7,8,0x1f,0xff,0xff,0xff,0x10,0,0xff,0x08])
                    respond(command, payload: Data([7]) + header)
                } else { respond(command, payload: Data(repeating: 0, count: 64)) }
            } else if command == 0x0391 && iclassDumpSuccess {
                respond(command, payload: Data([1,29,0,0,0,0,0]))
            } else if command == 0x0207 && iclassDumpSuccess {
                let image = Data((0..<2048).map { UInt8(($0 / 8) & 255) })
                for offset in stride(from: 0, to: image.count, by: 508) {
                    let header = Data([UInt8(offset & 255),UInt8((offset >> 8) & 255),0,0])
                    respond(0x0208, payload: header + image.subdata(in: offset..<min(offset + 508, image.count)))
                }
                respond(command, payload: Data())
            }
        }, output: { [self] part in lock.withLock { text += part } })
        engine.transportReady(true)
    }
    func hold() { lock.withLock { holdPing = true } }
    func respond(_ command: UInt16, payload: Data) {
        var bytes = [UInt8](repeating: 0, count: payload.count + 32)
        let length = payload.withUnsafeBytes { p in fixture_response(&bytes, bytes.count, command, p.bindMemory(to: UInt8.self).baseAddress, payload.count, 0) }
        var packet = Data(bytes.prefix(length))
        if malformed { packet[packet.count-1] ^= 0xff }
        if coalesced { packet.append(contentsOf: bytes.prefix(length)) }
        let response = packet
        delivery.async { [self] in
            if fragmented {
                for byte in response { engine.receive(Data([byte])); Thread.sleep(forTimeInterval: 0.002) }
            } else { engine.receive(response) }
        }
    }
}

@MainActor final class NativeClientTests: XCTestCase {
    func testUnlockedTerminalIClassReaderReachesNativeClientWithoutClassification() async throws {
        let peer = NativePeer()
        peer.attach()
        let connected = await peer.engine.connect()
        XCTAssertEqual(connected, 0)
        _ = await peer.engine.execute(try MobileTerminalInput.prepare("hf iclass reader"))
        XCTAssertTrue(peer.commands.contains(0x0394))
    }
    func testNativeIClassDumpCapturesFullClientTranscriptWithSharedParser() async throws {
        let peer = NativePeer(iclassDumpSuccess: true); peer.attach()
        let connected = await peer.engine.connect()
        XCTAssertEqual(connected, 0)
        let result = await peer.engine.execute(try MobileCommandGate.validate("hf iclass dump --ns", readOnly: true))
        XCTAssertEqual(result.status, 0)
        XCTAssertTrue(result.output.contains("Tag memory"))
        XCTAssertTrue(result.output.contains("Called with no save option"))
        XCTAssertTrue(peer.commands.contains(0x0391))
        XCTAssertTrue(peer.commands.contains(0x0207))
        var evidence = MobileScanEvidence()
        evidence.record(result, isRead: true)
        evidence.finishDump(result, expectedCSN: "01 02 03 04 05 06 07 08")
        XCTAssertEqual(evidence.output, result.output)
        XCTAssertEqual(evidence.capture?.regions.count, 32)
        XCTAssertEqual(evidence.capture?.coverage, .partial)
        XCTAssertEqual(evidence.capture?.rawOutput, result.output)
    }
    func testNativeIClassReadBlockReturnsRealClientOutputAndDumpFailureIsNotSuccess() async throws {
        let peer = NativePeer(); peer.attach()
        let connected = await peer.engine.connect()
        XCTAssertEqual(connected, 0)
        let block = try MobileCommandGate.validate("hf iclass rdbl --blk 0 -v", readOnly: true)
        let response = await peer.engine.execute(block)
        XCTAssertEqual(response.status, 0)
        XCTAssertTrue(response.output.contains("01 02 03 04 05 06 07 08"))
        XCTAssertTrue(response.output.contains("block"))
        XCTAssertTrue(peer.commands.contains(0x0396))
        let dump = await peer.engine.execute(try MobileCommandGate.validate("hf iclass dump --ns", readOnly: true))
        XCTAssertNotEqual(dump.status, 0)
        XCTAssertTrue(dump.output.contains("failed to read block 0,1,2"))
        var evidence = MobileScanEvidence()
        evidence.record(dump, isRead: true)
        evidence.finishDump(dump, expectedCSN: "01 02 03 04 05 06 07 08")
        XCTAssertEqual(evidence.output, dump.output)
        XCTAssertNil(evidence.capture)
        XCTAssertTrue(evidence.summary?.contains("did not complete") == true)
        XCTAssertFalse(peer.commands.contains(0x0397))
    }
    func testCompressionResourcesRoundTripThroughNativeLibrary() {
        XCTAssertEqual(fixture_lz4_roundtrip(), 1)
    }
    override func tearDown() async throws {
        NativeClientEngine.shared.transportReady(false)
        await NativeClientEngine.shared.disconnect()
    }
    func testActualCoreHandshakeReassemblesEveryBLEByte() async {
        let peer = NativePeer(fragmented: true); peer.attach()
        let connected = await peer.engine.connect()
        XCTAssertEqual(connected, 0)
        XCTAssertEqual(pc_runtime_capabilities(), pc_capabilities_version())
        XCTAssertEqual(peer.commands.prefix(2), [0x0109,0x0112])
        XCTAssertTrue(peer.encodedFramesValid)
    }
    func testTCPCoalescedFramesAndUpstreamDispatchStreamOutput() async {
        let peer = NativePeer(coalesced: true); peer.attach()
        let connected = await peer.engine.connect(); XCTAssertEqual(connected, 0)
        let response = await peer.engine.execute("hw ping --len 48")
        XCTAssertEqual(response.status, 0)
        XCTAssertTrue(response.output.contains("Ping response"))
        XCTAssertTrue(response.output.contains("ok"))
        XCTAssertTrue(peer.output.contains("Communicating with PM3"))
        XCTAssertTrue(peer.encodedFramesValid)
        let help = await peer.engine.execute("hf iclass dump -h")
        XCTAssertTrue(help.output.contains("hf iclass dump"))
        XCTAssertGreaterThan(help.output.split(separator: "\n").count, 4)
    }
    func testCapabilitiesMismatchFailsClosed() async {
        let peer = NativePeer(version: 255); peer.attach()
        let connected = await peer.engine.connect()
        XCTAssertNotEqual(connected, 0)
        XCTAssertEqual(pc_runtime_capabilities(), -1)
        XCTAssertTrue(peer.output.lowercased().contains("not the one expected"))
    }
    func testMalformedResponseCannotEstablishSession() async {
        let peer = NativePeer(malformed: true); peer.attach()
        let connected = await peer.engine.connect()
        XCTAssertNotEqual(connected, 0)
        XCTAssertEqual(pc_runtime_capabilities(), -1)
    }
    func testExplicitCancellationSendsBreakWithoutDisconnectAndReconnectStillWorks() async throws {
        let peer = NativePeer(); peer.attach()
        let connected = await peer.engine.connect(); XCTAssertEqual(connected, 0)
        peer.hold()
        let command = Task { await peer.engine.execute("hw ping") }
        for _ in 0..<100 {
            if peer.commands.count > 2 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        peer.engine.cancel()
        let stopped = await command.value
        XCTAssertTrue(stopped.cancelled)
        for _ in 0..<100 {
            if peer.commands.contains(0x0118) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(peer.commands.contains(0x0118))
        XCTAssertEqual(pc_runtime_capabilities(), pc_capabilities_version())
        peer.engine.transportReady(false); await peer.engine.disconnect()
        let next = NativePeer(); next.attach()
        let reconnected = await next.engine.connect(); XCTAssertEqual(reconnected, 0)
        let ping = await next.engine.execute("hw ping"); XCTAssertTrue(ping.output.contains("received"))
    }
    func testNativeIdentityAndCommandSpecificSafetyContract() throws {
        XCTAssertEqual(MobileClientIdentity.capabilities, 13)
        XCTAssertEqual(MobileClientIdentity.revision, "256f30f0fa7cb2fe84588f3d7ceb5eb3571a3363")
        XCTAssertGreaterThan(MobileClientContract.reviewedCommands.count, 900)
        XCTAssertEqual(try MobileCommandGate.validate("hw version", readOnly: true), "hw version")
        XCTAssertEqual(try MobileCommandGate.validate("hf iclass info", readOnly: true), "hf iclass info")
        XCTAssertThrowsError(try MobileCommandGate.validate("hf iclass wrbl -b 1 -d 0011223344556677", readOnly: true))
        XCTAssertThrowsError(try MobileCommandGate.validate("unreviewed", readOnly: true))
        XCTAssertEqual(try MobileCommandGate.validate("unreviewed", readOnly: false), "unreviewed")
        XCTAssertThrowsError(try MobileCommandGate.validate("hw bootloader", readOnly: false))
        XCTAssertThrowsError(try MobileCommandGate.validate("hw connect", readOnly: false))
        XCTAssertThrowsError(try MobileCommandGate.validate("script run anything", readOnly: false))
        XCTAssertEqual(try MobileTerminalInput.prepare("  hf iclass reader  "), "hf iclass reader")
        XCTAssertThrowsError(try MobileTerminalInput.prepare(" \n "))
        XCTAssertEqual(try MobileCommandGate.validate("hw bwm wifi status", readOnly: true), "hw bwm wifi status")
        XCTAssertEqual(try MobileCommandGate.validate("hw bwm charge on", readOnly: true), "hw bwm charge on")
        XCTAssertEqual(try MobileCommandGate.validate("hw bwm charge off", readOnly: true), "hw bwm charge off")
    }
    func testMobileEmulationImageRetainsExactBytesAndRemovesOnlyTemporaryCopy() throws {
        var bytes = Data(repeating: 1, count: 256)
        bytes.replaceSubrange(0..<8, with: [1,2,3,4,5,6,7,8]); bytes[8] = 31; bytes[12] = 0x10; bytes[13] = 0
        let image = try IClassImage(data: bytes, expectedCSN: "01 02 03 04 05 06 07 08")
        let package = try MobileEmulationImage(image: image)
        XCTAssertEqual(try Data(contentsOf: package.directory.appending(path: "image.bin")), bytes)
        XCTAssertTrue(package.loadCommand.hasPrefix("hf iclass eload -f "))
        package.remove()
        XCTAssertFalse(FileManager.default.fileExists(atPath: package.directory.path))
    }

    func testSharedParserRequiresPositivePM5IdentityForWirelessProfile() throws {
        let output = """
        [=] Output will be flushed after every print.
        
        [=] No preferences file will be loaded
        [+] execute command from commandline: hw version
        
        [+] Using UART port /dev/cu.usbmodem2101
        [+] Communicating with PM3 over USB-CDC
        [+] Max frame size: 4064 bytes
        [+] Emulator memory: 8192 bytes
        [=] No history will be recorded
        [usb|script] pm5 --> hw version
        
         [ Proxmark5 ]
        
         [ Client ]
          Iceman/master/release (git)-suspect  0cf15dcf2
          Compiler.................. Clang/LLVM Apple LLVM 21.0.0 (clang-2100.1.1.101)
          Platform.................. OSX / aarch64
          Readline/Linenoise support.absent
          QT GUI support............ absent
          Native BT support......... absent
          Python script support..... absent
          Python SWIG support....... absent
          Lua script support........ present ( 5.4.7 )
          Lua SWIG support.......... present
        
         [ Model ]
          Firmware.................. PM5
          External flash............ present
        
         [ ARM ]
          Bootrom.... Iceman/master/v4.21611-1714-gf76ae2b3f-suspect 2026-09-16 08:46:11 0cf15dcf2
          OS......... Iceman/master/v4.21611-1714-gf76ae2b3f-suspect 2026-09-16 08:46:11 0cf15dcf2
          Compiler... GCC 13.3.1 20240614
        
        
         [ Hardware ]
          --= uC: AT32F437
          --= Nonvolatile Program Memory Size: 1024 KB, Used: 355043 bytes (34%)
          --= Processor Unique ID: 0x180A590000C064540217B40D
        
        """
        let profile = try XCTUnwrap(DeviceProfileParser.parse(output, endpoint: ConnectionEndpoint(transport: .ble, address: "fixture"), expectedFamily: .proxmark5))
        XCTAssertTrue(profile.hardware.isProxmark5)
        XCTAssertEqual(profile.hardware.uniqueIdentifier, "0X180A590000C064540217B40D")
        XCTAssertEqual(profile.connection.transport, .ble)
        XCTAssertFalse(profile.isFirmwareManagementEligible)
        let wrong = DeviceProfileParser.parse(output.replacingOccurrences(of: "Firmware.................. PM5", with: "Firmware.................. PM3 GENERIC"), endpoint: ConnectionEndpoint(transport: .wifi, address: "fixture"), expectedFamily: .proxmark5)
        XCTAssertFalse(wrong?.hardware.isProxmark5 == true)
    }

}
