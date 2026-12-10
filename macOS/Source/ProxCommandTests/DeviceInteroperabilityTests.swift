import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct DeviceInteroperabilityTests {
    private func card(events: [DeviceProvenanceEvent] = []) -> SavedCard {
        SavedCard(id: UUID(), name: "Source",
                  identity: PhysicalCardIdentity(technology: "iCLASS / PicoPass", frequency: .hf,
                                                 identifier: "70 CF 52 1A FE FF 12 E0"),
                  readInformation: nil, scanRawOutput: "scan", readRawOutput: "read",
                  createdAt: .now, lastSeenAt: .now,
                  provenance: events.isEmpty ? nil : events)
    }

    @Test func provenanceBadgesDeduplicateWhileRolesRemainDistinct() {
        let events = [DeviceProvenanceEvent(family: .proxmark5, role: .read),
                      DeviceProvenanceEvent(family: .proxmark5, role: .verified),
                      DeviceProvenanceEvent(family: .iCopyX, role: .written)]
        #expect(DeviceProvenance.badges(for: events) == [.proxmark5, .iCopyX])
        #expect(events.map(\.role) == [.read, .verified, .written])
        #expect(PhysicalDeviceFamily.proxmark3.badge == "PM3")
        #expect(PhysicalDeviceFamily.proxmark3Easy.badge == "PM3")
        #expect(PhysicalDeviceFamily.icsDecoder.badge == "ICS Decoder")
    }

    @Test func targetLineageKeepsDecoderSourceAndWriterRolesDistinct() {
        let source = card(events: [DeviceProvenanceEvent(family: .icsDecoder, role: .decoded),
                                   DeviceProvenanceEvent(family: .proxmark5, role: .read)])
        let target = DeviceProvenance.derivedTargetEvents(from: source, writer: .iCopyX,
                                                          timestamp: .now)
        #expect(DeviceProvenance.badges(for: target) == [.icsDecoder, .iCopyX])
        #expect(target.map(\.role) == [.decoded, .written, .verified])
        #expect(target.allSatisfy { $0.sourceRecordID == source.id })
        #expect(!target.contains { $0.family == .icsDecoder && $0.role == .read })
    }

    @Test func legacyLibraryDoesNotInventProvenance() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CardLibraryStore(rootURL: root)
        let saved = card()
        try store.save(saved)
        let loaded = try #require(store.load().first)
        #expect(loaded.provenanceEvents.isEmpty)
        #expect(loaded.provenanceBadges.isEmpty)
        #expect(loaded.scanRawOutput == "scan")
    }

    @Test func libraryPersistsTypedProvenance() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let event = DeviceProvenanceEvent(family: .proxmark5, role: .read,
                                          timestamp: Date(timeIntervalSince1970: 1000))
        let store = CardLibraryStore(rootURL: root)
        try store.save(card(events: [event]))
        #expect(try store.load().first?.provenanceEvents == [event])
    }

    @Test func positivelyIdentifiedPM5ReadAddsPM5Provenance() throws {
        let fixtureURL = try #require(Bundle(for: DeviceInteroperabilityFixtureBundle.self)
            .url(forResource: "pm5-hw-version-live", withExtension: "txt"))
        let output = try String(contentsOf: fixtureURL, encoding: .utf8)
        let profile = try #require(DeviceProfileParser.parse(output,
            endpoint: ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem-test")))
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = CardLibrary(store: CardLibraryStore(rootURL: root))
        let scan = ScanResult(frequency: .hf, detection: .detected, technology: "iCLASS / PicoPass",
                              primaryIdentifier: "70 CF 52 1A FE FF 12 E0", identifierLabel: "CSN",
                              rawOutput: "scan", command: .hfSearch)
        let info = IClassCardInfo(technology: "iCLASS / PicoPass", csn: "70 CF 52 1A FE FF 12 E0",
                                  rawOutput: "read")
        let saved = try library.save(name: "Test", formFactor: "Card", scan: scan,
                                     information: info, profile: profile)
        #expect(saved.provenanceBadges == [.proxmark5])
        #expect(saved.provenanceEvents.map(\.role) == [.read])
    }

    @Test func operationalReadersShareCapabilitiesWhileFirmwareRemainsPM5Only() {
        #expect(DeviceOperationProfiles.proxmark5.permits(.scan))
        #expect(DeviceOperationProfiles.proxmark5.permits(.firmwareManagement))
        #expect(DeviceOperationProfiles.iCopyXFlash.permits(.scan))
        #expect(DeviceOperationProfiles.iCopyXFlash.permits(.controlledWrite))
        #expect(!DeviceOperationProfiles.iCopyXFlash.permits(.firmwareManagement))
        #expect(DeviceOperationProfiles.iCopyXFlash.permits(.terminal))
        #expect(DeviceOperationProfiles.iCopyXFlash.permits(.read))
        #expect(DeviceOperationProfiles.proxmark3.permits(.read))
        #expect(DeviceOperationProfiles.proxmark3.permits(.terminal))
        #expect(DeviceOperationProfiles.proxmark3.permits(.controlledWrite))
        #expect(!DeviceOperationProfiles.icsDecoder.permits(.decoderCredentialRead))
        #expect(!DeviceOperationProfiles.proxmark3.permits(.firmwareManagement))
        #expect(!DeviceOperationProfiles.proxmark3Easy.permits(.firmwareManagement))
        #expect(DeviceOperationProfiles.proxmark3.family != DeviceOperationProfiles.proxmark3Easy.family)
        #expect(DeviceOperationProfiles.proxmark3.clientResourceProfileID != DeviceOperationProfiles.proxmark3Easy.clientResourceProfileID)
        #expect(DeviceOperationProfiles.proxmark3.firmwareTrack != DeviceOperationProfiles.proxmark3Easy.firmwareTrack)
    }

    @Test func clientResourceSetsAreSeparateAndCompleteOnlyWithResources() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let pm5 = root.appending(path: "pm5")
        let iCopy = root.appending(path: "icopy")
        try FileManager.default.createDirectory(at: pm5, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: iCopy, withIntermediateDirectories: true)
        let profile = ClientResourceProfile(identifier: "icopy-x-flash-v1.1.5", family: .iCopyX,
                                            rootURL: iCopy, executableName: "proxmark3",
                                            requiredDirectories: ["resources", "dictionaries", "lualibs", "luascripts"])
        #expect(!profile.isComplete())
        try Data().write(to: profile.executableURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: profile.executableURL.path)
        for directory in profile.requiredDirectories {
            try FileManager.default.createDirectory(at: iCopy.appending(path: directory), withIntermediateDirectories: true)
        }
        #expect(profile.isComplete())
        #expect(DeviceClientSelection.client(for: DeviceOperationProfiles.iCopyXFlash,
                                             profiles: [profile]) == profile)
        #expect(!FileManager.default.fileExists(atPath: pm5.appending(path: "proxmark3").path))
    }

    @Test func serialCandidatesAreNotIdentifiedByPathAlone() {
        let candidates = ICSDecoderDiscoveryService.candidates(in: ["cu.usbserial-1", "tty.usbmodem2", "cu.Bluetooth"])
        #expect(candidates.count == 2)
        #expect(candidates.allSatisfy { $0.identifiedFamily == nil })
    }

    @Test func observedCH341USBIsTransportCandidateNotDecoderProtocolProof() async {
        let identity = ICSDecoderUSBIdentity(vendorID: 0x1A86, productID: 0x5523,
                                             deviceClass: 0xFF, subclass: 0x00,
                                             deviceProtocol: 0x02)
        let candidate = ICSDecoderDiscoveryService.usbCandidate(identity)
        #expect(candidate?.endpoint == .usb(identity))
        #expect(candidate?.identifiedFamily == nil)
        let transport = MockICSDecoderTransport()
        let session = ICSDecoderSession(transport: transport, profile: nil)
        do {
            _ = try await session.readCredential(at: .usb(identity))
            Issue.record("Unverified USB decoder was allowed")
        } catch {
            #expect(error is ICSDecoderAccessoryError)
        }
        #expect(transport.openCount == 0)
    }

    @Test func unverifiedDecoderProfileNeverOpensSerialPort() async {
        let transport = MockICSDecoderTransport()
        let session = ICSDecoderSession(transport: transport, profile: nil)
        do {
            _ = try await session.readCredential(at: .serial("/dev/cu.usbserial-1"))
            Issue.record("Unverified decoder was allowed")
        } catch {
            #expect(error is ICSDecoderAccessoryError)
        }
        #expect(transport.openCount == 0)
    }

    @Test func mockValidatedDecoderRequiresHandshakeAndPreservesRawOnlyData() async throws {
        let transport = MockICSDecoderTransport()
        transport.responses = [Data("MOCK-OK".utf8), Data("RAW:ABCD".utf8)]
        let profile = ICSDecoderProtocolProfile(identifier: "test-only", isValidated: true,
                                                handshakeRequest: Data([1]), credentialRequest: Data([2]),
                                                identifies: { $0 == Data("MOCK-OK".utf8) },
                                                decode: { response in
            guard response == Data("RAW:ABCD".utf8) else { throw ICSDecoderAccessoryError.malformedResponse }
            return ICSDecoderObservation(technology: nil, csn: nil, rawPACS: "ABCD",
                                         bitLength: nil, credentialFormat: nil, facilityCode: nil,
                                         cardNumber: nil, rawCredentialHex: nil, rawTrace: Data())
        })
        let result = try await ICSDecoderSession(transport: transport, profile: profile)
            .readCredential(at: .serial("/dev/cu.usbserial-1"))
        #expect(result.rawPACS == "ABCD")
        #expect(!result.isDecoded)
        #expect(result.rawTrace == Data("MOCK-OKRAW:ABCD".utf8))
        #expect(transport.closed)
    }

    @Test func mockDecoderRejectsWrongIdentityAndMalformedResponse() async {
        let profile = ICSDecoderProtocolProfile(identifier: "test-only", isValidated: true,
                                                handshakeRequest: Data([1]), credentialRequest: Data([2]),
                                                identifies: { $0 == Data("MOCK-OK".utf8) },
                                                decode: { _ in throw ICSDecoderAccessoryError.malformedResponse })
        let wrong = MockICSDecoderTransport()
        wrong.responses = [Data("OTHER".utf8)]
        do {
            _ = try await ICSDecoderSession(transport: wrong, profile: profile)
                .readCredential(at: .serial("/dev/cu.usbserial-1"))
            Issue.record("Wrong accessory identity was accepted")
        } catch { #expect(error is ICSDecoderAccessoryError) }
        #expect(wrong.closed)
        #expect(wrong.responses.isEmpty)

        let malformed = MockICSDecoderTransport()
        malformed.responses = [Data("MOCK-OK".utf8), Data([0xFF])]
        do {
            _ = try await ICSDecoderSession(transport: malformed, profile: profile)
                .readCredential(at: .serial("/dev/cu.usbserial-1"))
            Issue.record("Malformed credential was accepted")
        } catch { #expect(error is ICSDecoderAccessoryError) }
        #expect(malformed.closed)
    }

    @Test func mockDecoderPreservesOnlyPositivelyDecodedFields() async throws {
        let transport = MockICSDecoderTransport()
        transport.responses = [Data("MOCK-OK".utf8), Data("MOCK-CREDENTIAL".utf8)]
        let profile = ICSDecoderProtocolProfile(identifier: "test-only", isValidated: true,
                                                handshakeRequest: Data([1]), credentialRequest: Data([2]),
                                                identifies: { $0 == Data("MOCK-OK".utf8) },
                                                decode: { _ in
            ICSDecoderObservation(technology: "mock", csn: nil, rawPACS: "A1B2", bitLength: 26,
                                  credentialFormat: "mock-26", facilityCode: "1", cardNumber: "2",
                                  rawCredentialHex: "A1B2", rawTrace: Data())
        })
        let result = try await ICSDecoderSession(transport: transport, profile: profile)
            .readCredential(at: .serial("/dev/cu.usbserial-1"))
        #expect(result.isDecoded)
        #expect(result.csn == nil)
        #expect(result.facilityCode == "1")
        #expect(result.rawTrace == Data("MOCK-OKMOCK-CREDENTIAL".utf8))
    }

    @Test func mockDecoderPropagatesTimeoutAndDisconnectWithoutDecodedResult() async {
        let profile = ICSDecoderProtocolProfile(identifier: "test-only", isValidated: true,
                                                handshakeRequest: Data([1]), credentialRequest: Data([2]),
                                                identifies: { _ in true },
                                                decode: { _ in throw ICSDecoderAccessoryError.malformedResponse })
        let timeout = MockICSDecoderTransport()
        timeout.failure = CocoaError(.fileReadUnknown)
        do {
            _ = try await ICSDecoderSession(transport: timeout, profile: profile)
                .readCredential(at: .serial("/dev/cu.usbserial-1"), timeout: .milliseconds(10))
            Issue.record("Timeout was accepted")
        } catch { #expect(timeout.closed) }
        #expect(timeout.lastTimeout == .milliseconds(10))

        let disconnected = MockICSDecoderTransport()
        disconnected.responses = [Data("MOCK-OK".utf8)]
        do {
            _ = try await ICSDecoderSession(transport: disconnected, profile: profile)
                .readCredential(at: .serial("/dev/cu.usbserial-1"))
            Issue.record("Disconnect was accepted")
        } catch { #expect(disconnected.closed) }
    }
}

private final class DeviceInteroperabilityFixtureBundle {}

@MainActor
private final class MockICSDecoderTransport: ICSDecoderTransport {
    var openCount = 0
    var closed = false
    var responses: [Data] = []
    var failure: Error?
    var lastTimeout: Duration?

    func open(endpoint: ICSDecoderEndpoint) async throws { openCount += 1 }

    func exchange(_ request: Data, timeout: Duration) async throws -> Data {
        lastTimeout = timeout
        if let failure { throw failure }
        guard !responses.isEmpty else { throw ICSDecoderAccessoryError.disconnected }
        return responses.removeFirst()
    }

    func close() { closed = true }
}
